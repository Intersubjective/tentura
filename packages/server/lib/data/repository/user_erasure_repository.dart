import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/port/user_erasure_port.dart';

import '../database/tentura_db.dart';
import 'room_media_references_sql.dart';
import 'room_message_media_cleanup.dart';

/// Non-personal placeholders satisfying live beacon CHECK constraints (§4.5).
abstract final class UserErasureScrubPlaceholders {
  static const title = 'Deleted request';
  static const description = 'This request was deleted.';
}

@Singleton(as: UserErasurePort)
class UserErasureRepository implements UserErasurePort {
  UserErasureRepository(this._database);

  final TenturaDb _database;

  /// Read-only, point-in-time inventory for the operator. Null means no account.
  Future<
    ({int ownedBeacons, int childCommands, int roomAttachments, int images})?
  >
  preview({required String userId}) async {
    final row = await _database
        .customSelect(
          r'''
SELECT
  (SELECT count(*) FROM public.beacon WHERE user_id = u.id) AS owned_beacons,
  (SELECT count(*) FROM public.beacon_child_commands WHERE actor_user_id = u.id) AS child_commands,
  (SELECT count(*) FROM public.beacon_room_message_attachment a
   JOIN public.beacon_room_message m ON m.id = a.message_id
   WHERE m.author_id = u.id AND m.system_message_kind IS NULL) AS room_attachments,
  (SELECT count(*) FROM public.image WHERE owner_id = u.id) AS images
FROM public."user" u WHERE u.id = $1
''',
          variables: [Variable.withString(userId)],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : (
            ownedBeacons: row.read<int>('owned_beacons'),
            childCommands: row.read<int>('child_commands'),
            roomAttachments: row.read<int>('room_attachments'),
            images: row.read<int>('images'),
          );
  }

  @override
  Future<List<OwnedPublishedBeaconRow>> listOwnedPublishedBeacons({
    required String userId,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT id, status
FROM public.beacon
WHERE user_id = $1
  AND published_at IS NOT NULL
  AND status <> $2
ORDER BY id
''',
          variables: [
            Variable<String>(userId),
            Variable<int>(BeaconStatus.draft.smallintValue),
          ],
        )
        .get();
    return [
      for (final row in rows)
        OwnedPublishedBeaconRow(
          beaconId: row.read<String>('id'),
          status: BeaconStatus.fromSmallint(row.read<int>('status')),
        ),
    ];
  }

  @override
  Future<List<String>> listOwnedDraftBeaconIds({required String userId}) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT id
FROM public.beacon
WHERE user_id = $1
  AND status = $2
ORDER BY id
''',
          variables: [
            Variable<String>(userId),
            Variable<int>(BeaconStatus.draft.smallintValue),
          ],
        )
        .get();
    return [for (final row in rows) row.read<String>('id')];
  }

  @override
  Future<List<String>> scrubDeletedOwnedBeaconContent({
    required String beaconId,
    required String ownerId,
  }) =>
      scrubDeletedOwnedBeaconContents(beaconIds: [beaconId], ownerId: ownerId);

  @override
  Future<List<String>> scrubDeletedOwnedBeaconContents({
    required List<String> beaconIds,
    required String ownerId,
  }) async {
    if (beaconIds.isEmpty) return const [];
    final imageIds = await _collectBeaconOwnedImageIds(
      beaconIds: beaconIds,
      ownerId: ownerId,
    );
    await _database.customStatement(
      r'''
UPDATE public.beacon
      SET title = CASE WHEN kind = 1 THEN '' ELSE $3 END,
        description = CASE WHEN kind = 1 THEN '' ELSE $4 END,
        context = NULL, lat = NULL, long = NULL,
        address_label = NULL, start_at = NULL, end_at = NULL, deadline_date = NULL,
        tags = '', needs = '',
        primary_need_slug = NULL, cover_image_id = NULL, cover_thumb_image_id = NULL,
        cover_source = 0
      WHERE id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))
        AND user_id = $2''',
      [
        jsonEncode(beaconIds),
        ownerId,
        UserErasureScrubPlaceholders.title,
        UserErasureScrubPlaceholders.description,
      ],
    );
    await _database.customStatement(
      r'''
DELETE FROM public.beacon_image WHERE beacon_id = ANY(
        ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))''',
      [jsonEncode(beaconIds)],
    );
    await _database.customStatement(
      r'''
DELETE FROM public.beacon_image_stage WHERE beacon_id = ANY(
        ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))''',
      [jsonEncode(beaconIds)],
    );
    if (imageIds.isEmpty) return const [];
    return _deleteImageRows(userId: ownerId, imageIds: imageIds);
  }

  @override
  Future<List<String>> hardDeleteOwnedDraftBeacon({
    required String beaconId,
    required String ownerId,
  }) => hardDeleteOwnedDraftBeacons(beaconIds: [beaconId], ownerId: ownerId);

  @override
  Future<List<String>> hardDeleteOwnedDraftBeacons({
    required List<String> beaconIds,
    required String ownerId,
  }) async {
    if (beaconIds.isEmpty) return const [];
    final imageIds = await _collectBeaconOwnedImageIds(
      beaconIds: beaconIds,
      ownerId: ownerId,
    );
    final parameters = [
      jsonEncode(beaconIds),
      ownerId,
      BeaconStatus.draft.smallintValue,
    ];
    const ownedDrafts = r'''
id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))
AND user_id = $2 AND status = $3
''';
    // Capture draft recipients before the parent and its grants cascade away.
    await _database.customStatement(
      '''
SELECT public.notify_erased_request_dependents(id, user_id, true)
FROM public.beacon WHERE kind = 0 AND $ownedDrafts
''',
      parameters,
    );
    await deleteRoomMessagesWithMedia(
      _database,
      'm.beacon_id IN (SELECT id FROM public.beacon WHERE $ownedDrafts)',
      parameters,
      erasingUserId: ownerId,
    );
    await _database.customStatement(
      'DELETE FROM public.beacon WHERE $ownedDrafts',
      parameters,
    );
    if (imageIds.isEmpty) return const [];
    return _deleteImageRows(userId: ownerId, imageIds: imageIds);
  }

  @override
  Future<void> deleteUserScopedEvaluationAndCapabilityRows({
    required String userId,
  }) async {
    // The review-era tables were dropped by m0203 (A6); only the
    // capability-event cleanup remains.
    await _database.customStatement(
      r'''
DELETE FROM public.person_capability_event
WHERE observer_user_id = $1 OR subject_user_id = $1
''',
      [userId],
    );
  }

  @override
  Future<void> deleteOrdinaryRoomMessagesAuthoredByUser({
    required String userId,
  }) => deleteRoomMessagesWithMedia(
    _database,
    r'm.author_id = $1 AND m.system_message_kind IS NULL',
    [userId],
    erasingUserId: userId,
  );

  @override
  Future<List<String>> deleteOwnedImageRows({required String userId}) async {
    // user.image_id is ON DELETE RESTRICT: release the avatar first.
    await _database.customStatement(
      r'UPDATE public."user" SET image_id = NULL WHERE id = $1',
      [userId],
    );
    return _deleteImageRows(userId: userId);
  }

  Future<List<String>> _collectBeaconOwnedImageIds({
    required List<String> beaconIds,
    required String ownerId,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT DISTINCT image_id::text AS id
FROM (
  SELECT bi.image_id
  FROM public.beacon_image bi
  WHERE bi.beacon_id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))
  UNION
  SELECT b.cover_image_id
  FROM public.beacon b
  WHERE b.id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb))) AND b.user_id = $2 AND b.cover_image_id IS NOT NULL
  UNION
  SELECT b.cover_thumb_image_id
  FROM public.beacon b
  WHERE b.id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb))) AND b.user_id = $2 AND b.cover_thumb_image_id IS NOT NULL
  UNION
  SELECT s.image_id
  FROM public.beacon_image_stage s
  WHERE s.beacon_id = ANY(ARRAY(SELECT jsonb_array_elements_text($1::jsonb)))
) owned
WHERE image_id IS NOT NULL
''',
          variables: [
            Variable<String>(jsonEncode(beaconIds)),
            Variable<String>(ownerId),
          ],
        )
        .get();
    return [for (final row in rows) row.read<String>('id')];
  }

  /// Intermediate beacon scrubs leave referenced images for the final pass.
  /// The final pass detaches every owned image that something still
  /// references, including one whose own message was deleted before the
  /// erasure, and removes the rest.
  Future<List<String>> _deleteImageRows({
    required String userId,
    List<String>? imageIds,
  }) async {
    final predicate = imageIds == null
        ? r'i.owner_id = $1'
        : r'''
i.owner_id = $1 AND i.id IN (
  SELECT jsonb_array_elements_text($2::jsonb)::uuid
)
''';
    final parameters = [userId, if (imageIds != null) jsonEncode(imageIds)];
    // Stabilize the reference check against concurrent FK inserts.
    await _database.customStatement('''
SELECT i.id FROM public.image i WHERE $predicate ORDER BY i.id FOR UPDATE
''', parameters);
    if (imageIds == null) {
      await _database.customStatement(
        detachReferencedOwnedImagesSql(r'$1'),
        parameters,
      );
    }
    final deleted = await _database
        .customSelect(
          '''
DELETE FROM public.image i
WHERE $predicate AND NOT (${roomImageReferenceSql('i.id')})
RETURNING i.id::text AS id
''',
          variables: [for (final value in parameters) Variable<String>(value)],
        )
        .get();
    return [for (final row in deleted) row.read<String>('id')];
  }
}
