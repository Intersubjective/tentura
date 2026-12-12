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
String roomFileReferenceSql(String key, {String? excludingMessage}) =>
    '''
EXISTS (
  SELECT 1 FROM public.beacon_room_message_attachment a
  WHERE a.file_url = $key
    ${excludingMessage == null ? '' : 'AND a.message_id <> $excludingMessage'}
)
OR EXISTS (
  SELECT 1 FROM public.post_draft_attachment a WHERE a.file_url = $key
)
OR ${factAttachmentReferenceSql('fileKey', key, file: true)}
''';
