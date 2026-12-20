import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/consts/people_tag_consts.dart'
    show
        kPersonTagColors,
        kPersonTagMaxMembers,
        kPersonTagMaxTags,
        kPersonTagSourceFromAutoTag,
        kPersonTagSourceFromRequest,
        kPersonTagSourceInherited,
        kPersonTagSourceManual;
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart';
import 'owner_graph_unit_of_work.dart';
import 'people_tag_capacity.dart';
import 'phantom_tag_transfer.dart';

/// The two-way block test of `block_hides`, as an anti-join on a member row.
const _notBlockedSql = r'''
NOT EXISTS (
  SELECT 1 FROM public.user_block ub
   WHERE (ub.blocker_id = $1 AND ub.blocked_id = m.person_id)
      OR (ub.blocker_id = m.person_id AND ub.blocked_id = $1))
''';

const _listedMembersSql =
    '''
SELECT m.tag_id, m.person_id, m.source, false AS is_phantom
  FROM public.person_tag_member m
 WHERE m.owner_id = \$1 AND $_notBlockedSql
UNION ALL
SELECT p.tag_id, p.phantom_id, p.source, true
  FROM ($activePhantomTagMembersSql) p
''';

const _skippedSql = r'''
UPDATE public.person_tag_suggestion_state
   SET consecutive_skips = CASE WHEN consecutive_skips + 1 >= 3
                                THEN 0 ELSE consecutive_skips + 1 END,
       silenced_until = CASE WHEN consecutive_skips + 1 >= 3
                             THEN now() + interval '30 days'
                             ELSE silenced_until END,
       updated_at = now()
 WHERE owner_id = $1
''';

const _acceptedSql = r'''
UPDATE public.person_tag_suggestion_state
   SET consecutive_skips = 0, updated_at = now() WHERE owner_id = $1
''';

const _disabledSql = r'''
UPDATE public.person_tag_suggestion_state
   SET disabled = true, updated_at = now() WHERE owner_id = $1
''';

const _enabledSql = r'''
UPDATE public.person_tag_suggestion_state
   SET disabled = false, silenced_until = NULL, updated_at = now()
 WHERE owner_id = $1
''';

/// `person_tag`, `person_tag_member`, `person_tag_revision` and
/// `person_tag_op_log` (m0261). Each mutation is one transaction under a
/// shared owner-graph scope, so replays and order changes never interleave.
@Injectable(
  as: ScopedPeopleTagsRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
class PeopleTagsRepository implements ScopedPeopleTagsRepositoryPort {
  PeopleTagsRepository(TenturaDb database)
    : this.withOwnerGraph(database, OwnerGraphUnitOfWork(database));

  @FactoryMethod()
  PeopleTagsRepository.withOwnerGraph(
    this._database,
    this._ownerGraph, {
    this._lockStepHook,
  });

  /// The most people one tag can hold.

  final TenturaDb _database;
  final OwnerGraphTransactionPort _ownerGraph;
  final LockStepHook? _lockStepHook;

  @override
  Future<List<PersonTag>> list(String ownerId) =>
      _list(ownerId, withCounts: true);

  @override
  Future<PersonTag> create({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String name,
    required String glyph,
    int? color,
    int? fromAutoKind,
    String? fromBeaconId,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: PersonTag.fromJson,
    run: (_) async {
      final tags = await _list(ownerId);
      _checkRoom(tags);
      await _checkNameFree(ownerId, name);
      final copied = await _sourcePeople(
        ownerId,
        fromAutoKind: fromAutoKind,
        fromBeaconId: fromBeaconId,
      );
      final tag = _newTag(
        tags,
        name: name,
        glyph: glyph,
        color: color,
      );
      await _insert(ownerId, tag);
      if (copied != null) {
        await _database.customStatement(
          r'''
INSERT INTO public.person_tag_member (tag_id, owner_id, person_id, source)
SELECT $1::text, $2::text, p, $4::int FROM unnest($3::text[]) AS p
''',
          [
            tag.id,
            ownerId,
            TypedValue(Type.textArray, copied.personIds),
            copied.source,
          ],
        );
      }
      return PersonTag(
        id: tag.id,
        name: tag.name,
        glyph: tag.glyph,
        color: tag.color,
        ord: tag.ord,
        count: copied?.personIds.length ?? 0,
      );
    },
    encode: (t) => t.toJson(),
  );

  @override
  Future<PersonTag> update({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String id,
    String? name,
    String? glyph,
    int? color,
    int? ord,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: PersonTag.fromJson,
    run: (_) async {
      final tags = await _list(ownerId);
      final current = _find(tags, id);
      if (name != null) await _checkNameFree(ownerId, name, exceptId: id);
      await _writeTagFields(
        ownerId,
        id,
        name ?? current.name,
        glyph ?? current.glyph,
        color ?? current.color,
      );
      if (ord != null) {
        final ids = [for (final t in tags) t.id]
          ..remove(id)
          ..insert(ord.clamp(1, tags.length) - 1, id);
        await _writeOrder(ownerId, ids);
      }
      return (await _list(ownerId, withCounts: true)).singleWhere(
        (t) => t.id == id,
      );
    },
    encode: (t) => t.toJson(),
  );

  @override
  Future<PersonTagSnapshot> delete({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String id,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: (json) => PersonTagSnapshot.fromJson(json, stored: true),
    run: (_) async {
      final tags = await _list(ownerId, withCounts: true);
      final tag = _find(tags, id);
      final snapshot = await _snapshot(tag);
      await _database.customStatement(
        r'DELETE FROM public.person_tag WHERE owner_id = $1 AND id = $2',
        [ownerId, id],
      );
      await _writeOrder(ownerId, [
        for (final t in tags)
          if (t.id != id) t.id,
      ]);
      return snapshot;
    },
    encode: (s) => {...s.toJson(), 'tag': s.tag.toGraphQL()},
  );

  @override
  Future<PersonTag> restore({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required PersonTagSnapshot snapshot,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: PersonTag.fromJson,
    run: (_) async {
      final tags = await _list(ownerId);
      _checkRoom(tags);
      await _checkNameFree(ownerId, snapshot.tag.name);
      final taken = await _database
          .customSelect(
            r'SELECT 1 FROM public.person_tag WHERE id = $1',
            variables: [Variable.withString(snapshot.tag.id)],
          )
          .get();
      if (taken.isNotEmpty) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
        );
      }
      final position = snapshot.tag.ord.clamp(1, tags.length + 1);
      await _insert(
        ownerId,
        PersonTag(
          id: snapshot.tag.id,
          name: snapshot.tag.name,
          glyph: snapshot.tag.glyph,
          color: snapshot.tag.color,
          ord: tags.length + 1,
        ),
      );
      if (snapshot.members.any(
        (m) => m.kind == PersonTagSnapshotMemberKind.person,
      )) {
        await _lockStepHook?.pause(LockStepHook.tagRestoreBeforeMemberFk);
      }
      await _restoreMembers(ownerId, snapshot);
      await requirePersonTagCapacity(_database, ownerId, [snapshot.tag.id]);
      final ids = [for (final t in tags) t.id]
        ..insert(position - 1, snapshot.tag.id);
      await _writeOrder(ownerId, ids);
      return (await _list(ownerId, withCounts: true)).singleWhere(
        (t) => t.id == snapshot.tag.id,
      );
    },
    encode: (t) => t.toJson(),
  );

  @override
  Future<T> withApplyUndo<T>({
    required String ownerId,
    required Set<String> existingIds,
    required Future<AppliedTagIds> Function() write,
    required Future<T> Function(String handle, AppliedTagIds ids) complete,
  }) => _ownerGraph.run({ownerId}, ownerId, (_) async {
    await _ensureRevision(ownerId);
    final revision = await _lockRevision(ownerId);
    final tags = await _list(ownerId);
    final before = [
      for (final id in existingIds) (await _snapshot(_find(tags, id))).toJson(),
    ];
    final ids = await write();
    final stored = await _database
        .customSelect(
          r'''
INSERT INTO public.person_tag_apply_undo
       (owner_id, after_revision, snapshot, created_ids)
VALUES ($1, $2, $3::jsonb, $4::text[])
RETURNING id::text AS handle
''',
          variables: [
            Variable.withString(ownerId),
            // Tag changes publish exactly one revision at commit.
            Variable.withInt(revision + 1),
            Variable.withString(jsonEncode(before)),
            Variable(TypedValue(Type.textArray, ids.created)),
          ],
        )
        .getSingle();
    return complete(stored.read<String>('handle'), ids);
  });

  @override
  Future<PersonTag> restoreApply({
    required String ownerId,
    required String handle,
    required String clientOpId,
    required String fingerprint,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: PersonTag.fromJson,
    run: (_) async {
      final stored = await _database
          .customSelect(
            r'''
SELECT after_revision, snapshot::text AS snapshot, created_ids
FROM public.person_tag_apply_undo WHERE owner_id = $1 AND id = $2::uuid
''',
            variables: [
              Variable.withString(ownerId),
              Variable.withString(handle),
            ],
          )
          .getSingleOrNull();
      // Do not overwrite any tag state written after this assistant edit.
      if (stored == null ||
          await _lockRevision(ownerId) != stored.read<int>('after_revision')) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.snapshotNotFound,
        );
      }
      final saved = jsonDecode(stored.read<String>('snapshot'));
      if (saved is! List<Object?>) throw StateError('Invalid stored tag undo');
      final before = [
        for (final entry in saved)
          PersonTagSnapshot.fromJson(entry, stored: true),
      ];
      final created = stored.read<List<Object?>>('created_ids').cast<String>();
      // For a creation-only undo the existing mutation's non-null result
      // describes one of the removed tags, not a tag re-created by undo.
      final receipt = before.isNotEmpty
          ? before.first.tag
          : _find(await _list(ownerId), created.first);
      if (created.isNotEmpty) {
        await _database.customStatement(
          r'DELETE FROM public.person_tag WHERE owner_id = $1 AND id = ANY($2::text[])',
          [ownerId, TypedValue(Type.textArray, created)],
        );
      }
      // Reverse edits in write order so names freed by a later edit are
      // available before an earlier tag takes its old name back.
      for (final snapshot in before.reversed) {
        final tag = snapshot.tag;
        await _writeTagFields(ownerId, tag.id, tag.name, tag.glyph, tag.color);
        for (final kind in PersonTagSnapshotMemberKind.values) {
          final table = switch (kind) {
            PersonTagSnapshotMemberKind.person => 'person_tag_member',
            PersonTagSnapshotMemberKind.phantom => 'phantom_tag_member',
          };
          await _database.customStatement(
            'DELETE FROM public.$table '
            r'WHERE owner_id = $1 AND tag_id = $2 AND NOT (membership_id = ANY($3::text[]::uuid[]))',
            [
              ownerId,
              tag.id,
              TypedValue(Type.textArray, [
                for (final member in snapshot.members)
                  if (member.kind == kind) member.membershipId,
              ]),
            ],
          );
        }
        await _restoreMembers(ownerId, snapshot);
      }
      await _database.customStatement(
        r'DELETE FROM public.person_tag_apply_undo WHERE owner_id = $1 AND id = $2::uuid',
        [ownerId, handle],
      );
      return receipt;
    },
    encode: (tag) => tag.toGraphQL(),
  );

  Future<int> _lockRevision(String ownerId) async =>
      (await _database
              .customSelect(
                r'SELECT revision FROM public.person_tag_revision WHERE owner_id = $1 FOR UPDATE',
                variables: [Variable.withString(ownerId)],
              )
              .getSingle())
          .read<int>('revision');

  Future<void> _writeTagFields(
    String ownerId,
    String id,
    String name,
    String glyph,
    int color,
  ) => _database.customStatement(
    r'''
UPDATE public.person_tag
   SET name = $3, glyph = $4, color = $5, updated_at = now()
 WHERE owner_id = $1 AND id = $2
''',
    [ownerId, id, name, glyph, color],
  );

  Future<PersonTagSnapshot> _snapshot(PersonTag tag) async {
    final id = tag.id;
    final members = await _database
        .customSelect(
          r'''
SELECT false AS is_phantom, person_id AS id, membership_id::text AS membership_id,
     source
FROM public.person_tag_member WHERE tag_id = $1
UNION ALL
SELECT true, phantom_id, membership_id::text, source
FROM public.phantom_tag_member WHERE tag_id = $1
ORDER BY is_phantom, id
''',
          variables: [Variable.withString(id)],
        )
        .get();
    return PersonTagSnapshot(
      tag: tag,
      members: [
        for (final member in members)
          PersonTagSnapshotMember(
            kind: member.read<bool>('is_phantom')
                ? PersonTagSnapshotMemberKind.phantom
                : PersonTagSnapshotMemberKind.person,
            id: member.read<String>('id'),
            membershipId: member.read<String>('membership_id'),
            source: member.read<int>('source'),
          ),
      ],
    );
  }

  Future<void> _restoreMembers(
    String ownerId,
    PersonTagSnapshot snapshot,
  ) async {
    for (final kind in PersonTagSnapshotMemberKind.values) {
      final members = snapshot.members.where((member) => member.kind == kind);
      if (members.isEmpty) continue;
      await _database.customStatement(
        switch (kind) {
          PersonTagSnapshotMemberKind.person =>
            r'''
INSERT INTO public.person_tag_member
     (tag_id, owner_id, person_id, source, membership_id)
SELECT $1, $2, u.id, m.source, m.membership_id::uuid
FROM unnest($3::text[], $4::smallint[], $5::text[]) WITH ORDINALITY
     AS m(id, source, membership_id, snapshot_order)
JOIN public."user" u ON u.id = m.id
 WHERE u.id <> $2
 ORDER BY m.snapshot_order
 -- Recheck the parent after a concurrent delete before inserting the FK.
 FOR KEY SHARE OF u
ON CONFLICT DO NOTHING
''',
          PersonTagSnapshotMemberKind.phantom =>
            r'''
INSERT INTO public.phantom_tag_member
     (tag_id, owner_id, phantom_id, source, membership_id)
SELECT $1, $2, p.id, m.source, m.membership_id::uuid
FROM unnest($3::text[], $4::smallint[], $5::text[]) WITH ORDINALITY
     AS m(id, source, membership_id, snapshot_order)
JOIN public.phantom p ON p.id = m.id
 WHERE p.owner_id = $2
 AND (p.merged_at IS NULL OR p.merged_user_id IS NOT NULL
      OR p.current_merge_id IS NOT NULL)
 ORDER BY m.snapshot_order
ON CONFLICT DO NOTHING
''',
        },
        [
          snapshot.tag.id,
          ownerId,
          TypedValue(Type.textArray, [
            for (final member in members) member.id,
          ]),
          TypedValue(Type.smallIntegerArray, [
            for (final member in members) member.source,
          ]),
          TypedValue(Type.textArray, [
            for (final member in members) member.membershipId,
          ]),
        ],
      );
    }
  }

  @override
  Future<void> applyMembers({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required List<PersonTagMemberOp> ops,
  }) async {
    final operations = [
      for (final op in ops) (op: op, isPhantom: op.personId.startsWith('PH')),
    ];
    // A manual add addressed to an active entry can wait behind its merge.
    // An edit addressed to an entry that was already merged stays invalid.
    final eligibleAdds =
        {
          for (final (:op, :isPhantom) in operations)
            if (isPhantom && op.add && op.source == kPersonTagSourceManual)
              op.personId,
        }..removeAll([
          for (final (:op, :isPhantom) in operations)
            if (isPhantom && !op.add) op.personId,
        ]);
    final activeAdds = eligibleAdds.isEmpty
        ? const <String>[]
        : (await _database
                  .customSelect(
                    r'''
SELECT id FROM public.phantom
WHERE owner_id = $1 AND id = ANY($2::text[]) AND merged_at IS NULL
''',
                    variables: [
                      Variable.withString(ownerId),
                      Variable(
                        TypedValue(Type.textArray, eligibleAdds.toList()),
                      ),
                    ],
                  )
                  .get())
              .map((row) => row.read<String>('id'))
              .toList();

    await _idempotent<bool>(
      ownerId,
      clientOpId,
      fingerprint,
      decode: (_) => true,
      run: (scope) => _applyMembers(scope, ownerId, operations, activeAdds),
      encode: (ok) => {'ok': ok},
    );
  }

  @override
  Future<void> requireOwnedTags(String ownerId, Iterable<String> ids) async {
    final tagIds = {for (final t in await _list(ownerId)) t.id};
    if (!tagIds.containsAll(ids)) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.tagNotFound,
      );
    }
  }

  @override
  Future<void> addImportedPhantoms(
    OwnerGraphScope scope, {
    required String ownerId,
    required Map<String, List<String>> tagsByPhantom,
    bool importedTag = true,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final imported = importedTag ? await _importedTagId(ownerId) : null;
    final operations = [
      for (final MapEntry(key: id, value: tagIds) in tagsByPhantom.entries)
        for (final tagId in {?imported, ...tagIds})
          (
            op: PersonTagMemberOp(
              tagId: tagId,
              personId: id,
              add: true,
              source: kPersonTagSourceManual,
            ),
            isPhantom: true,
          ),
    ];
    if (operations.isNotEmpty) {
      await _applyMembers(scope, ownerId, operations, const []);
    }
  }

  Future<String> _importedTagId(String ownerId) async {
    final tags = await _list(ownerId);
    var tag = tags
        .where((tag) => tag.name.toLowerCase() == 'imported')
        .firstOrNull;
    if (tag == null) {
      _checkRoom(tags);
      tag = _newTag(tags, name: 'Imported', glyph: '📥');
      await _insert(ownerId, tag);
    }
    return tag.id;
  }

  Future<bool> _applyMembers(
    OwnerGraphScope scope,
    String ownerId,
    List<({PersonTagMemberOp op, bool isPhantom})> operations,
    List<String> activeAdds,
  ) async {
    await requireOwnedTags(ownerId, operations.map((entry) => entry.op.tagId));
    final peopleToAdd = {
      for (final (:op, :isPhantom) in operations)
        if (op.add && !isPhantom) op.personId,
    }.toList();
    final phantomIds = {
      for (final (:op, :isPhantom) in operations)
        if (isPhantom) op.personId,
    }.toList();
    // Validate against the current rows after acquiring the owner scope.
    final known = await _database
        .customSelect(
          r'''
SELECT id, NULL::text AS merge_id FROM public."user" WHERE id = ANY($1::text[])
UNION ALL
SELECT p.id, m.id AS merge_id FROM public.phantom p
LEFT JOIN public.phantom_merge m ON m.id = p.current_merge_id
  AND m.owner_id = p.owner_id AND m.phantom_id = p.id
  AND m.user_id = p.merged_user_id AND m.undone_at IS NULL
WHERE p.id = ANY($2::text[]) AND p.owner_id = $3
  AND (p.merged_at IS NULL OR (p.id = ANY($4::text[]) AND m.id IS NOT NULL))
''',
          variables: [
            Variable(TypedValue(Type.textArray, peopleToAdd)),
            Variable(TypedValue(Type.textArray, phantomIds)),
            Variable.withString(ownerId),
            Variable(TypedValue(Type.textArray, activeAdds)),
          ],
        )
        .get();
    if (known.length != peopleToAdd.length + phantomIds.length) {
      throw PeopleTagsPersonUnavailableException();
    }
    if (operations.any(
      (entry) =>
          entry.isPhantom &&
          entry.op.add &&
          entry.op.source != kPersonTagSourceManual,
    )) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
      );
    }
    final mergeIds = {
      for (final row in known)
        if (row.readNullable<String>('merge_id') case final String mergeId)
          row.read<String>('id'): mergeId,
    };
    final transfers = <({String mergeId, String tagId})>[];
    for (final (op: o, :isPhantom) in operations) {
      final (table, memberId) = isPhantom
          ? ('phantom_tag_member', 'phantom_id')
          : ('person_tag_member', 'person_id');
      if (o.add) {
        const unlessBlocked = r'''
 WHERE NOT EXISTS (
   SELECT 1 FROM public.user_block ub
    WHERE (ub.blocker_id = $2 AND ub.blocked_id = $3)
       OR (ub.blocker_id = $3 AND ub.blocked_id = $2))
''';
        final inserted = await _database.customUpdate(
          '''
INSERT INTO public.$table (tag_id, owner_id, $memberId, source)
SELECT \$1::text, \$2::text, \$3::text, \$4::int
${isPhantom ? '' : unlessBlocked}
ON CONFLICT DO NOTHING
''',
          variables: [
            Variable.withString(o.tagId),
            Variable.withString(ownerId),
            Variable.withString(o.personId),
            Variable.withInt(o.source),
          ],
        );
        final mergeId = mergeIds[o.personId];
        if (inserted != 0 && mergeId != null) {
          transfers.add((mergeId: mergeId, tagId: o.tagId));
        }
      } else if (o.keep) {
        if (isPhantom) continue;
        await _database.customStatement(
          '''
UPDATE public.person_tag_member SET source = $kPersonTagSourceManual
 WHERE tag_id = \$1 AND owner_id = \$2 AND person_id = \$3 AND source = \$4
''',
          [o.tagId, ownerId, o.personId, kPersonTagSourceInherited],
        );
      } else {
        await _database.customStatement(
          '''
DELETE FROM public.$table
 WHERE tag_id = \$1 AND owner_id = \$2 AND $memberId = \$3
''',
          [o.tagId, ownerId, o.personId],
        );
      }
    }
    // Explicit account edits in this batch precede the transfer, so an
    // explicitly added membership never becomes owned by the merge's Undo.
    for (final (:mergeId, :tagId) in transfers) {
      if (!await transferPhantomTags(
        _database,
        scope,
        ownerId: ownerId,
        mergeId: mergeId,
        tagId: tagId,
      )) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
        );
      }
    }
    await requirePersonTagCapacity(_database, ownerId, {
      for (final entry in operations) entry.op.tagId,
    });
    return true;
  }

  @override
  Future<List<PersonTagMembers>> memberships(String ownerId) async {
    final rows = await _database
        .customSelect(
          '''
WITH members AS ($_listedMembersSql)
SELECT t.id AS tag_id,
       coalesce(
         array_agg(m.person_id ORDER BY m.person_id)
           FILTER (WHERE m.person_id IS NOT NULL),
         '{}'::text[]) AS person_ids,
       coalesce(
         array_agg(m.source::integer ORDER BY m.person_id)
           FILTER (WHERE m.person_id IS NOT NULL),
         '{}'::integer[]) AS sources,
       coalesce(
         array_agg(m.person_id ORDER BY m.person_id)
           FILTER (WHERE m.source = $kPersonTagSourceInherited),
         '{}'::text[]) AS inherited_ids,
       coalesce(
         array_agg(CASE WHEN public.block_hides(\$1, g.ancestor_user_id)
                        THEN NULL ELSE g.ancestor_user_id END
                   ORDER BY m.person_id)
           FILTER (WHERE m.source = $kPersonTagSourceInherited),
         '{}'::text[]) AS inviter_ids
  FROM public.person_tag t
  LEFT JOIN members m ON m.tag_id = t.id
  LEFT JOIN public.invite_genealogy g
    ON g.descendant_user_id = m.person_id
   AND m.source = $kPersonTagSourceInherited
 WHERE t.owner_id = \$1
 GROUP BY t.id, t.ord, t.created_at
 ORDER BY t.ord, t.created_at, t.id
''',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    return [
      for (final r in rows)
        PersonTagMembers(
          tagId: r.read<String>('tag_id'),
          members: _membersOf(
            r.read<List<dynamic>>('person_ids').cast<String>(),
            r.read<List<dynamic>>('sources').cast<int>(),
          ),
          inherited: _inheritedOf(
            r.read<List<dynamic>>('inherited_ids').cast<String>(),
            r.read<List<dynamic>>('inviter_ids').cast<String?>(),
          ),
        ),
    ];
  }

  static List<PersonTagMember> _membersOf(
    List<String> personIds,
    List<int> sources,
  ) => [
    for (final (i, id) in personIds.indexed) (personId: id, source: sources[i]),
  ];

  static List<PersonTagInherited> _inheritedOf(
    List<String> personIds,
    List<String?> inviterIds,
  ) => [
    for (var i = 0; i < personIds.length; i++)
      PersonTagInherited(personId: personIds[i], inviterId: inviterIds[i]),
  ];

  @override
  Future<List<String>> tagIdsOf(String ownerId, String personId) async {
    final rows = await _database
        .customSelect(
          '''
SELECT t.id
  FROM public.person_tag t
  JOIN public.person_tag_member m ON m.tag_id = t.id
 WHERE t.owner_id = \$1 AND m.person_id = \$2 AND $_notBlockedSql
 ORDER BY t.ord, t.created_at, t.id
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(personId),
          ],
        )
        .get();
    return [for (final r in rows) r.read<String>('id')];
  }

  @override
  Future<List<PersonAutoTagSummary>> autoTags(String ownerId) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT a.kind::int AS kind, count(*)::int AS count, p.show_in_filters
  FROM public.person_auto_tags($1, NULL) a
  LEFT JOIN public.person_auto_tag_pref p
    ON p.owner_id = $1 AND p.kind = a.kind
 GROUP BY a.kind, p.show_in_filters
 ORDER BY a.kind
''',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    return [
      for (final r in rows)
        PersonAutoTagSummary(
          kind: r.read<int>('kind'),
          count: r.read<int>('count'),
          showInFilters:
              r.readNullable<bool>('show_in_filters') ??
              PersonAutoTagKind.fromSmallint(
                r.read<int>('kind'),
              ).defaultShowInFilters,
        ),
    ];
  }

  @override
  Future<PersonAutoTagSummary> setAutoTagPref({
    required String ownerId,
    required int kind,
    required bool showInFilters,
  }) => _ownerGraph.run({ownerId}, ownerId, (_) async {
    await _database.customStatement(
      'INSERT INTO public.person_auto_tag_pref '
      r'(owner_id, kind, show_in_filters) VALUES ($1, $2, $3) '
      'ON CONFLICT (owner_id, kind) '
      'DO UPDATE SET show_in_filters = EXCLUDED.show_in_filters',
      [ownerId, kind, showInFilters],
    );
    final count = await _database
        .customSelect(
          'SELECT count(*)::int AS c '
          r'FROM public.person_auto_tags($1, NULL) WHERE kind = $2',
          variables: [Variable.withString(ownerId), Variable.withInt(kind)],
        )
        .getSingle();
    return PersonAutoTagSummary(
      kind: kind,
      count: count.read<int>('c'),
      showInFilters: showInFilters,
    );
  });

  @override
  Future<List<String>> autoTagMembers(String ownerId, int kind) async {
    final rows = await _database
        .customSelect(
          r'SELECT peer_id FROM public.person_auto_tags($1, NULL) '
          r'WHERE kind = $2 ORDER BY peer_id',
          variables: [Variable.withString(ownerId), Variable.withInt(kind)],
        )
        .get();
    return [for (final r in rows) r.read<String>('peer_id')];
  }

  @override
  Future<List<PersonAutoTagOf>> autoTagsOf(
    String ownerId,
    String personId,
  ) async {
    final rows = await _database
        .customSelect(
          'SELECT kind::int AS kind, n, direction::int AS direction '
          r'FROM public.person_auto_tags($1, ARRAY[$2]::text[]) '
          'ORDER BY kind',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(personId),
          ],
        )
        .get();
    return [
      for (final r in rows)
        PersonAutoTagOf(
          kind: r.read<int>('kind'),
          n: r.read<int>('n'),
          direction: r.read<int>('direction'),
        ),
    ];
  }

  @override
  Future<PersonTagSuggestionState> suggestionState(String ownerId) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT NOT disabled AND (silenced_until IS NULL OR silenced_until <= now())
         AS can_suggest,
       silenced_until::text AS silenced_until,
       disabled
  FROM public.person_tag_suggestion_state
 WHERE owner_id = $1
''',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    if (rows.isEmpty) {
      return const PersonTagSuggestionState(canSuggest: true, disabled: false);
    }
    final r = rows.single;
    final until = r.readNullable<String>('silenced_until');
    return PersonTagSuggestionState(
      canSuggest: r.read<bool>('can_suggest'),
      disabled: r.read<bool>('disabled'),
      silencedUntil: until == null ? null : DateTime.parse(until).toUtc(),
    );
  }

  @override
  Future<PersonTagSuggestionState> recordSuggestion({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String outcome,
  }) => _idempotent(
    ownerId,
    clientOpId,
    fingerprint,
    decode: PersonTagSuggestionState.fromJson,
    run: (_) async {
      await _database.customStatement(
        r'''
INSERT INTO public.person_tag_suggestion_state (owner_id)
VALUES ($1) ON CONFLICT (owner_id) DO NOTHING
''',
        [ownerId],
      );
      await _database.customStatement(
        switch (outcome) {
          'skipped' => _skippedSql,
          'accepted' => _acceptedSql,
          'disabled' => _disabledSql,
          _ => _enabledSql,
        },
        [ownerId],
      );
      return suggestionState(ownerId);
    },
    encode: (s) => s.toJson(),
  );

  Future<T> _idempotent<T>(
    String ownerId,
    String clientOpId,
    String fingerprint, {
    required T Function(Map<String, dynamic>) decode,
    required Future<T> Function(OwnerGraphScope scope) run,
    required Map<String, dynamic> Function(T) encode,
  }) => _ownerGraph.run({ownerId}, ownerId, (scope) async {
    await _lockStepHook?.pause(LockStepHook.tagAfterScope);
    final logged = await _database
        .customSelect(
          'SELECT fingerprint, result::text AS result '
          'FROM public.person_tag_op_log '
          r'WHERE owner_id = $1 AND client_op_id = $2',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(clientOpId),
          ],
        )
        .get();
    if (logged.isNotEmpty) {
      if (logged.single.read<String>('fingerprint') != fingerprint) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.opIdReused,
        );
      }
      return decode(
        jsonDecode(logged.single.read<String>('result'))
            as Map<String, dynamic>,
      );
    }
    final result = await run(scope);
    await _database.customStatement(
      r'''
INSERT INTO public.person_tag_op_log
  (owner_id, client_op_id, fingerprint, result)
VALUES ($1, $2, $3, $4::jsonb)
''',
      [ownerId, clientOpId, fingerprint, jsonEncode(encode(result))],
    );
    return result;
  });

  Future<List<PersonTag>> _list(
    String ownerId, {
    bool withCounts = false,
  }) async {
    final rows = await _database
        .customSelect(
          'SELECT id, name, glyph, color, ord FROM public.person_tag '
          r'WHERE owner_id = $1 ORDER BY ord, created_at, id',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    final counts = withCounts && rows.isNotEmpty
        ? await _counts(ownerId)
        : const <String, ({int count, int off})>{};
    return [
      for (final r in rows)
        PersonTag(
          id: r.read<String>('id'),
          name: r.read<String>('name'),
          glyph: r.read<String>('glyph'),
          color: r.read<int>('color'),
          ord: r.read<int>('ord'),
          count: counts[r.read<String>('id')]?.count ?? 0,
          countOffField: counts[r.read<String>('id')]?.off ?? 0,
        ),
    ];
  }

  /// Members per tag, blocked people left out, and of those the ones off the
  /// owner's Field: not visible (the transaction-memoised closed form, no
  /// MeritRank call of its own), not a bond, contact or pinned person. The
  /// visible set is only read when a registered member is left.
  Future<Map<String, ({int count, int off})>> _counts(String ownerId) async {
    final rows = await _database
        .customSelect(
          '''
WITH live AS MATERIALIZED ($_listedMembersSql),
visible AS MATERIALIZED (
  SELECT public.person_visible_peer_ids_tx(\$1, '') AS ids
   WHERE EXISTS (SELECT 1 FROM live WHERE NOT is_phantom)
),
near AS MATERIALIZED (
  SELECT vu.object AS id FROM public.vote_user vu
   WHERE vu.subject = \$1 AND vu.amount > 0
  UNION
  SELECT b.peer_id FROM public.person_bond_peers(\$1) b
  UNION
  SELECT a.person_id FROM public.constellation_anchor a
   WHERE a.viewer_id = \$1 AND a.person_id IS NOT NULL
)
SELECT l.tag_id,
       count(*) AS member_count,
       count(*) FILTER (
         WHERE NOT l.is_phantom
           AND NOT (l.person_id = ANY(
                 coalesce((SELECT v.ids FROM visible v), '{}'::text[])))
           AND NOT EXISTS (SELECT 1 FROM near n WHERE n.id = l.person_id)
       ) AS off_field_count
  FROM live l
 GROUP BY l.tag_id
''',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('tag_id'): (
          count: r.read<int>('member_count'),
          off: r.read<int>('off_field_count'),
        ),
    };
  }

  PersonTag _find(List<PersonTag> tags, String id) => tags.firstWhere(
    (t) => t.id == id,
    orElse: () => throw PeopleTagsException(
      peopleTagsCode: PeopleTagsExceptionCode.tagNotFound,
    ),
  );

  /// The people a new tag is pre-filled with, or null for an empty tag.
  /// Blocked people (either direction) and the owner are left out; more than
  /// 1000 left throws memberLimitReached instead of truncating.
  Future<({List<String> personIds, int source})?> _sourcePeople(
    String ownerId, {
    int? fromAutoKind,
    String? fromBeaconId,
  }) async {
    if (fromAutoKind == null && fromBeaconId == null) return null;
    final int source;
    final List<String> candidates;
    if (fromAutoKind != null) {
      source = kPersonTagSourceFromAutoTag;
      candidates = await autoTagMembers(ownerId, fromAutoKind);
    } else {
      source = kPersonTagSourceFromRequest;
      final beacon = await _database
          .customSelect(
            r'''
SELECT EXISTS (
  SELECT 1 FROM public.beacon b
    JOIN public.beacon_member me
      ON me.beacon_id = b.id AND me.user_id = $2
   WHERE b.id = $1 AND b.kind = 0) AS ok
''',
            variables: [
              Variable.withString(fromBeaconId!),
              Variable.withString(ownerId),
            ],
          )
          .getSingle();
      if (!beacon.read<bool>('ok')) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
        );
      }
      final rows = await _database
          .customSelect(
            r'''
SELECT DISTINCT user_id FROM public.beacon_member
 WHERE beacon_id = $1 AND user_id <> $2
 ORDER BY user_id
''',
            variables: [
              Variable.withString(fromBeaconId),
              Variable.withString(ownerId),
            ],
          )
          .get();
      candidates = [for (final r in rows) r.read<String>('user_id')];
    }
    final rows = await _database
        .customSelect(
          r'''
SELECT p AS person_id FROM unnest($2::text[]) AS m(p)
 WHERE p <> $1
   AND NOT EXISTS (
     SELECT 1 FROM public.user_block ub
      WHERE (ub.blocker_id = $1 AND ub.blocked_id = m.p)
         OR (ub.blocker_id = m.p AND ub.blocked_id = $1))
 ORDER BY p
''',
          variables: [
            Variable.withString(ownerId),
            Variable(TypedValue(Type.textArray, candidates)),
          ],
        )
        .get();
    if (rows.length > kPersonTagMaxMembers) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.memberLimitReached,
      );
    }
    return (
      personIds: [for (final r in rows) r.read<String>('person_id')],
      source: source,
    );
  }

  void _checkRoom(List<PersonTag> tags) {
    if (tags.length >= kPersonTagMaxTags) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.tagLimitReached,
      );
    }
  }

  PersonTag _newTag(
    List<PersonTag> tags, {
    required String name,
    required String glyph,
    int? color,
  }) => PersonTag(
    id: generateId('PT'),
    name: name,
    glyph: glyph,
    color: color ?? tags.length % kPersonTagColors,
    ord: tags.length + 1,
  );

  Future<void> _checkNameFree(
    String ownerId,
    String name, {
    String? exceptId,
  }) async {
    final rows = await _database
        .customSelect(
          'SELECT 1 FROM public.person_tag '
          r'WHERE owner_id = $1 AND lower(name) = lower($2) AND id <> $3',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(name),
            Variable.withString(exceptId ?? ''),
          ],
        )
        .get();
    if (rows.isNotEmpty) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.tagNameTaken,
      );
    }
  }

  /// Also creates the owner's revision row with their first tag.
  Future<void> _insert(String ownerId, PersonTag tag) async {
    await _database.customStatement(
      r'''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ($1, $2, $3, $4, $5, $6)
''',
      [tag.id, ownerId, tag.name, tag.glyph, tag.color, tag.ord],
    );
    await _ensureRevision(ownerId);
  }

  Future<void> _ensureRevision(String ownerId) => _database.customStatement(
    r'''
INSERT INTO public.person_tag_revision (owner_id) VALUES ($1)
ON CONFLICT (owner_id) DO NOTHING
''',
    [ownerId],
  );

  /// Dense `ord` 1..n following [orderedIds].
  Future<void> _writeOrder(String ownerId, List<String> orderedIds) async {
    for (var i = 0; i < orderedIds.length; i++) {
      await _database.customStatement(
        r'''
UPDATE public.person_tag SET ord = $3
 WHERE owner_id = $1 AND id = $2 AND ord <> $3
''',
        [ownerId, orderedIds[i], i + 1],
      );
    }
  }
}
