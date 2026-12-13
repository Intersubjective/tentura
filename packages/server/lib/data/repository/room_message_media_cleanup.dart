import '../database/tentura_db.dart';
import 'room_media_references_sql.dart';

/// Removes a set of messages and retires only media not referenced outside
/// that set. The caller supplies an internal SQL predicate on `m` and owns
/// the transaction so the deletes and cleanup jobs commit together.
Future<void> deleteRoomMessagesWithMedia(
  TenturaDb db,
  String messagePredicate,
  List<Object> parameters, {
  String? erasingUserId,
}) async {
  // Lock the sources against attachment inserts and Fact pins.
  await db.customStatement('''
SELECT m.id FROM public.beacon_room_message m
WHERE $messagePredicate ORDER BY m.id FOR UPDATE
''', parameters);
  // Shared keys can be retired by concurrent writers deleting different
  // messages. Serialize their decisions, then read references in a new
  // statement so the next lock holder sees the preceding commit.
  await db.customStatement('''
SELECT public.lock_private_object_gc_key(key)
FROM (
  SELECT DISTINCT a.file_url AS key FROM public.beacon_room_message_attachment a
  JOIN public.beacon_room_message m ON m.id = a.message_id
  WHERE ($messagePredicate) AND a.file_url <> '' ORDER BY key
) AS keys
''', parameters);
  await db.customStatement('''
SELECT i.id FROM public.image i
WHERE i.id IN (
  SELECT a.image_id FROM public.beacon_room_message_attachment a
  JOIN public.beacon_room_message m ON m.id = a.message_id
  WHERE $messagePredicate
) ORDER BY i.id FOR UPDATE
''', parameters);
  const doomedIds = 'SELECT id FROM doomed_messages';
  final detachSharedImages = erasingUserId == null
      ? ''
      : '''
detached_images AS (
  ${detachReferencedOwnedImagesSql('\$${parameters.length + 1}', candidates: 'SELECT image_id FROM attachments', excludingMessages: doomedIds)}
),
''';
  await db.customStatement(
    '''
WITH doomed_messages AS MATERIALIZED (
  SELECT m.id FROM public.beacon_room_message m WHERE $messagePredicate
),
attachments AS MATERIALIZED (
  SELECT id, image_id, file_url FROM public.beacon_room_message_attachment
  WHERE message_id IN ($doomedIds)
),
$detachSharedImages
purged_images AS (
  DELETE FROM public.image i
  WHERE i.id IN (SELECT image_id FROM attachments)
    AND NOT (${roomImageReferenceSql('i.id', excludingMessages: doomedIds)})
  RETURNING i.id, i.author_id
),
queued_images AS (
  INSERT INTO public.image_object_gc (image_id, author_id)
  SELECT id, author_id FROM purged_images
  ON CONFLICT (image_id) DO NOTHING
),
queued_files AS (
  INSERT INTO public.private_object_gc (object_key)
  SELECT DISTINCT doomed.file_url FROM attachments doomed
  WHERE doomed.file_url <> ''
    AND NOT (${roomFileReferenceSql('doomed.file_url', excludingMessages: doomedIds)})
    AND NOT EXISTS (
      SELECT 1 FROM attachments sibling
      WHERE sibling.file_url = doomed.file_url
        AND ${factAttachmentReferenceSql('id', 'sibling.id', file: true)}
    )
  ON CONFLICT (object_key) DO NOTHING
)
DELETE FROM public.beacon_room_message WHERE id IN ($doomedIds)
''',
    [
      ...parameters,
      ?erasingUserId,
    ],
  );
}

/// Erasure keeps an owned image that other content still references: the
/// row stays with no owner, so the object is not collected. [candidates]
/// narrows the images considered, and references held by [excludingMessages]
/// don't count. An avatar on the account being erased isn't a surviving
/// reference.
String detachReferencedOwnedImagesSql(
  String owner, {
  String? candidates,
  String? excludingMessages,
}) =>
    '''
UPDATE public.image i SET retained_after_erasure = true
WHERE i.owner_id = $owner
  ${candidates == null ? '' : 'AND i.id IN ($candidates)'}
  AND (${roomImageReferenceSql('i.id', excludingMessages: excludingMessages, excludingAvatarOwner: owner)})
''';
