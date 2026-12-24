import 'package:tentura_server/consts/beacon_room_consts.dart';

/// Match server-owned attachment snapshots, including historical revisions that
/// a Fact can restore. The field and value are SQL expressions, not user data.
String factAttachmentReferenceSql(
  String field,
  String value, {
  bool file = false,
}) {
  final kind = file ? ", 'kind', ${BeaconRoomMessageAttachmentKind.file}" : '';
  return '''
EXISTS (
  SELECT 1 FROM public.beacon_fact_card_revision r
  WHERE r.attachments_json @> jsonb_build_array(jsonb_build_object('$field', $value$kind))
)
''';
}

/// The same file path can be shared by multiple room messages, or held by a
/// Fact revision. A Post draft may still own the file before publication.
String roomFileReferenceSql(String key, {String? excludingMessages}) =>
    '''
EXISTS (
  SELECT 1 FROM public.beacon_room_message_attachment a
  WHERE a.file_url = $key
    ${excludingMessages == null ? '' : 'AND a.message_id NOT IN ($excludingMessages)'}
)
OR EXISTS (
  SELECT 1 FROM public.post_draft_attachment a WHERE a.file_url = $key
)
OR ${factAttachmentReferenceSql('fileKey', key, file: true)}
''';

/// References that can keep an image alive independently of its uploader.
String roomImageReferenceSql(
  String id, {
  String? excludingMessages,
  String? excludingAvatarOwner,
}) =>
    '''
EXISTS (
  SELECT 1 FROM public.beacon_room_message_attachment a WHERE a.image_id = $id
    ${excludingMessages == null ? '' : 'AND a.message_id NOT IN ($excludingMessages)'}
)
OR ${factAttachmentReferenceSql('imageId', '$id::text')}
OR EXISTS (SELECT 1 FROM public.post_draft_attachment d WHERE d.image_id = $id)
OR EXISTS (SELECT 1 FROM public.beacon_image b WHERE b.image_id = $id)
OR EXISTS (SELECT 1 FROM public.beacon_image_stage s WHERE s.image_id = $id)
OR EXISTS (SELECT 1 FROM public.beacon b WHERE b.cover_thumb_image_id = $id)
OR EXISTS (
  SELECT 1 FROM public."user" u WHERE u.image_id = $id
    ${excludingAvatarOwner == null ? '' : 'AND u.id <> $excludingAvatarOwner'}
)
''';
