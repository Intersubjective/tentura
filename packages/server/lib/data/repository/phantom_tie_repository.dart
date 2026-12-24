import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_tie_repository_port.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';
import 'owner_graph_unit_of_work.dart';
import 'shared_phantom_sql.dart';

@LazySingleton(as: PhantomTieRepositoryPort)
final class PhantomTieRepository implements PhantomTieRepositoryPort {
  const PhantomTieRepository(this._db);

  final TenturaDb _db;

  @override
  Future<Set<String>> phantomOwners(
    PersonSubject from,
    PersonSubject to,
  ) async => (await _owners(from, to)).values.toSet();

  Future<Map<String, String>> _owners(
    PersonSubject from,
    PersonSubject to, {
    bool lockActive = false,
  }) async {
    final rows = await _db
        .customSelect(
          r'SELECT id, owner_id FROM public.phantom WHERE id IN ($1, $2)'
          '${lockActive ? ' AND merged_at IS NULL ORDER BY id FOR SHARE' : ''}',
          variables: [
            Variable<String>(from.phantomId),
            Variable<String>(to.phantomId),
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('id'): row.read<String>('owner_id'),
    };
  }

  @override
  Future<String?> create(
    OwnerGraphScope scope, {
    required String id,
    required String author,
    required PersonSubject from,
    required PersonSubject to,
    required PhantomTieKind kind,
  }) async {
    requireOwnerGraphScope(_db, scope, author);
    final owners = await _owners(from, to, lockActive: true);
    if (!scope.ownerIds.containsAll(owners.values) ||
        (from.kind == PersonSubjectKind.phantom && owners[from.id] != author) ||
        !await _canSeeDestination(author, to, owners[to.id])) {
      return null;
    }

    final rows = await _db.customWriteReturning(
      r'''
INSERT INTO public.phantom_tie
  (id, author_id, from_user_id, from_phantom_id, to_user_id, to_phantom_id, kind)
VALUES ($1, $2, $3, $4, $5, $6, $7)
ON CONFLICT ON CONSTRAINT phantom_tie_author_ends_kind_key DO NOTHING
RETURNING id
''',
      variables: [
        Variable.withString(id),
        Variable.withString(author),
        Variable<String>(from.userId),
        Variable<String>(from.phantomId),
        Variable<String>(to.userId),
        Variable<String>(to.phantomId),
        Variable.withString(kind.value),
      ],
    );
    if (rows.isEmpty) {
      throw const IdDuplicateException(
        description: 'Suggested tie already exists',
      );
    }
    await _notifyAuthor(author);
    return rows.single.read<String>('id');
  }

  Future<bool> _canSeeDestination(
    String author,
    PersonSubject to,
    String? phantomOwner,
  ) async {
    if (to.kind == PersonSubjectKind.phantom) {
      if (phantomOwner == null) return false;
      if (phantomOwner == author) return true;
      final row = await _db
          .customSelect(
            r'''
SELECT p.id FROM public.phantom p
WHERE p.id = $2 AND
'''
            '${visibleSharedPhantomPredicateSql()}',
            variables: [
              Variable.withString(author),
              Variable.withString(to.id),
              Variable.withString(kConstellationContext),
            ],
          )
          .getSingleOrNull();
      return row != null;
    }
    if (to.id == author) return true;
    final row = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT u.id FROM public."user" u
WHERE u.id = \$3 AND NOT public.block_hides(\$1, u.id)
  AND u.id IN (SELECT id FROM population)
FOR KEY SHARE OF u
''',
          variables: [
            Variable.withString(author),
            Variable.withString(kConstellationContext),
            Variable.withString(to.id),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<bool> delete(OwnerGraphScope scope, String author, String id) async {
    requireOwnerGraphScope(_db, scope, author);
    final count = await _db.customUpdate(
      r'DELETE FROM public.phantom_tie WHERE author_id = $1 AND id = $2',
      variables: [Variable.withString(author), Variable.withString(id)],
      updateKind: UpdateKind.delete,
    );
    if (count == 0) return false;
    await _notifyAuthor(author);
    return true;
  }

  // Use the same private Field invalidation as an entry change. The enclosing
  // owner transaction delivers it to the author's sessions only on commit.
  Future<void> _notifyAuthor(String author) => _db.customStatement(
    r'''
SELECT public.emit_realtime_entity_change_strict(
  'phantom', $1::text, 'update', ARRAY[$1::text]
)
''',
    [author],
  );

  @override
  Future<List<PhantomTie>> list(String author) => _db
      .customSelect(
        'SELECT * FROM (${phantomTieRowsSql()}) AS ties ORDER BY created_at, id',
        variables: [
          Variable.withString(author),
          Variable.withString(kConstellationContext),
        ],
      )
      .map(phantomTieFromRow)
      .get();
}

/// Resolves ties for the viewer ($1). Field reads supply unblocked peers ($2)
/// and the capped foreign_phantoms CTE. Standalone reads supply context ($2).
String phantomTieRowsSql({bool forField = false}) {
  final authors = forField
      ? r'(t.author_id = $1 OR (t.author_id = ANY($2::text[])'
            ' AND $sharedPhantomsEnabledSql))'
      : r't.author_id = $1';
  final visibleForeignPhantom = forField
      ? 'p.id IN (SELECT id FROM foreign_phantoms)'
      : visibleSharedPhantomPredicateSql(contextSql: r'$2');
  // Pending links resolve privately on ties authored by the entry's owner (D25).
  return '''
WITH resolved AS (
  SELECT t.id, t.author_id, t.kind, t.created_at,
         coalesce(t.from_user_id,
           CASE WHEN f.merged_at IS NULL THEN f.id ELSE f.merged_user_id END
         ) AS from_id,
         coalesce(t.to_user_id,
           CASE WHEN d.merged_at IS NULL THEN d.id ELSE d.merged_user_id END
         ) AS to_id
  FROM public.phantom_tie t
  LEFT JOIN public.phantom f ON f.id = t.from_phantom_id
  LEFT JOIN public.phantom d ON d.id = t.to_phantom_id
  WHERE $authors
    AND NOT EXISTS (
      SELECT 1
      FROM (VALUES (f.owner_id, f.merge_origin, f.current_merge_id),
                   (d.owner_id, d.merge_origin, d.current_merge_id)
      ) AS endpoint(owner_id, origin, merge_id)
      WHERE endpoint.origin = ${PhantomMergeOrigin.manualLink.code}
        AND (t.author_id <> \$1 OR endpoint.owner_id <> \$1)
        AND NOT EXISTS (
          SELECT 1 FROM public.phantom_link_proposal proposal
          WHERE proposal.merge_id = endpoint.merge_id AND proposal.state = 'confirmed'
        )
    )
)
SELECT id, author_id, kind, from_id, to_id, created_at FROM resolved
WHERE from_id IS NOT NULL AND to_id IS NOT NULL
  AND (author_id <> \$1 OR NOT EXISTS (
    SELECT 1 FROM public.phantom p
    WHERE p.id IN (resolved.from_id, resolved.to_id)
      AND p.owner_id <> \$1
      AND ($visibleForeignPhantom) IS NOT TRUE
  ))
''';
}

PhantomTie phantomTieFromRow(QueryRow row) => (
  id: row.read<String>('id'),
  fromId: row.read<String>('from_id'),
  toId: row.read<String>('to_id'),
  kind:
      PhantomTieKind.fromValue(row.read<String>('kind')) ??
      (throw StateError('Invalid stored tie kind')),
);
