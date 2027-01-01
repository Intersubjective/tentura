import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/entity/field_search_result.dart';
import 'package:tentura_server/domain/entity/person_field_items_page.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/field_visibility_repository_port.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';
import 'field_search_reader.dart';

// An outgoing block keeps the viewer's live person pin on the Field. Let
// them hide that pin and keep the hide on the next read, without exposing
// someone who blocked the viewer (including a mutual block).
const _fieldPeople =
    '''
$fieldPopulationCtesSql, people AS (
  SELECT u.id, u.display_name FROM public."user" u
  WHERE u.id <> \$1 AND (
    (u.id IN (SELECT id FROM population) AND NOT public.block_hides(\$1, u.id))
    OR (
      EXISTS (
        SELECT 1 FROM public.constellation_anchor a
        JOIN public.user_block b ON b.blocker_id = a.viewer_id AND b.blocked_id = a.person_id
        WHERE a.viewer_id = \$1 AND a.person_id = u.id AND a.tombstone_at IS NULL
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.user_block b
        WHERE b.blocker_id = u.id AND b.blocked_id = \$1
      )
    )
  )
)
''';

@LazySingleton(as: FieldVisibilityRepositoryPort)
final class FieldVisibilityRepository implements FieldVisibilityRepositoryPort {
  const FieldVisibilityRepository(this._database);

  final TenturaDb _database;

  @override
  Future<FieldSearchResult> search({
    required String viewerId,
    required String context,
    required List<String> words,
  }) => FieldSearchReader(_database).read(
    viewerId: viewerId,
    context: context,
    words: words,
  );

  @override
  Future<PersonFieldItemsPage> personItems({
    required String viewerId,
    required String personId,
    required PersonFieldBucket bucket,
    required List<String> words,
    PersonFieldCursor? cursor,
  }) => FieldSearchReader(_database).readPersonItems(
    viewerId: viewerId,
    personId: personId,
    bucket: bucket,
    words: words,
    cursor: cursor,
  );

  @override
  Future<void> setHidden({
    required String viewerId,
    required FieldTargetKind targetKind,
    required String targetId,
    required bool hidden,
    FieldHideDuration? duration,
  }) => _database.withMutatingUser(viewerId, () async {
    final variables = [
      Variable.withString(viewerId),
      Variable.withInt(targetKind.value),
      Variable.withString(targetId),
    ];
    // Unhiding only removes the viewer's own row, so it needs no read access
    // and stays idempotent after the viewer loses it.
    if (hidden) {
      final person = targetKind == FieldTargetKind.person;
      final readable = await _database
          .customSelect(
            person
                ? 'WITH $_fieldPeople SELECT id FROM people WHERE id = \$3'
                : r'''
SELECT b.id FROM public.beacon b
WHERE b.id = $3 AND b.kind = $2
  AND public.beacon_can_read_content(b.id, $1)
  AND public.field_can_hide($1, b.kind, b.id, b.user_id)
FOR SHARE
''',
            variables: person
                ? [
                    variables.first,
                    Variable.withString(kConstellationContext),
                    variables.last,
                  ]
                : variables,
          )
          .get();
      if (readable.isEmpty) {
        throw const UnauthorizedException(
          description: 'Viewer cannot hide target',
        );
      }
    }
    await _database.customUpdate(
      hidden
          ? r'''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id, expires_at)
VALUES ($1, $2, $3, now() + $4::integer * interval '1 hour')
ON CONFLICT (viewer_id, target_kind, target_id) DO UPDATE
SET hidden_at = EXCLUDED.hidden_at, expires_at = EXCLUDED.expires_at
WHERE NOT public.field_hide_is_effective(
  field_hidden.viewer_id, field_hidden.target_kind,
  field_hidden.target_id, field_hidden.hidden_at, field_hidden.expires_at
)
'''
          : r'''
DELETE FROM public.field_hidden
WHERE viewer_id = $1 AND target_kind = $2 AND target_id = $3
''',
      variables: [...variables, if (hidden) Variable<int>(duration?.hours)],
    );
  });

  @override
  Future<List<FieldHiddenItem>> hiddenItems({
    required String viewerId,
    DateTime? before,
  }) async {
    final rows = await _database
        .customSelect(
          '''
WITH $_fieldPeople, hidden AS (
  SELECT * FROM public.field_hidden h
  WHERE h.viewer_id = \$1
    AND public.field_hide_is_effective(h.viewer_id, h.target_kind, h.target_id, h.hidden_at, h.expires_at)
    AND (\$3::timestamptz IS NULL OR h.hidden_at < \$3::timestamptz)
)
SELECT h.target_kind::int, h.target_id, h.hidden_at::text AS hidden_at,
       h.expires_at::text AS expires_at, b.user_id AS author_id, author.display_name AS author_name,
       CASE WHEN b.kind = 1 THEN COALESCE(root.body, '') ELSE b.title END AS title
FROM hidden h
JOIN public.beacon b ON b.id = h.target_id AND b.kind = h.target_kind
LEFT JOIN public."user" author ON author.id = b.user_id
LEFT JOIN public.beacon_room_message root
  ON root.id = b.post_root_message_id AND root.beacon_id = b.id
WHERE public.beacon_can_read_content(b.id, \$1)
UNION ALL
SELECT h.target_kind::int, h.target_id, h.hidden_at::text, h.expires_at::text, p.id, p.display_name, COALESCE(p.display_name, p.id)
FROM hidden h JOIN people p ON p.id = h.target_id
WHERE h.target_kind = ${FieldTargetKind.person.value}
ORDER BY hidden_at DESC, target_kind DESC, target_id DESC
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(kConstellationContext),
            Variable<String>(before?.toUtc().toIso8601String()),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          targetKind: FieldTargetKind.parse(row.read<int>('target_kind')),
          targetId: row.read<String>('target_id'),
          title: row.read<String>('title'),
          authorId: row.read<String>('author_id'),
          authorName: row.readNullable<String>('author_name'),
          hiddenAt: DateTime.parse(row.read<String>('hidden_at')).toUtc(),
          expiresAt: switch (row.readNullable<String>('expires_at')) {
            final String at => DateTime.parse(at).toUtc(),
            null => null,
          },
        ),
    ];
  }
}
