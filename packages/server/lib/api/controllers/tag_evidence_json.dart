import 'dart:convert';

import 'package:tentura_server/domain/port/capability_tag_evidence_port.dart';

Map<String, Object?> tagEvidenceEventJson(TagEvidenceEvent event) => {
  'kind': event.kind.value,
  'actorUserId': event.actorUserId,
  'actorVisible': event.actorUserId != null,
  'occurredAt': _utcDay(event.occurredAt).toIso8601String(),
  'beacon': switch (event.beacon) {
    final b? => {'id': b.id, 'title': b.title},
    null => null,
  },
  'beaconVisible': event.beaconVisible,
  'role': event.kind.role,
  'tier': event.tier.name,
};

// Only the public event loses precision. The cursor must distinguish events
// on the same day.
DateTime _utcDay(DateTime timestamp) {
  final utc = timestamp.toUtc();
  return DateTime.utc(utc.year, utc.month, utc.day);
}

// Both transports page by the same timestamp and id. MCP additionally signs
// the payload for the grant and the requested person and tag.
String tagEvidenceCursorPayload(TagEvidenceCursor cursor) =>
    jsonEncode([cursor.occurredAt.toIso8601String(), cursor.id]);

TagEvidenceCursor? parseTagEvidenceCursor(String? payload) {
  if (payload == null) return null;
  if (jsonDecode(payload) case [
    final String at,
    final String id,
  ] when id.isNotEmpty && id.length <= 256) {
    return (occurredAt: DateTime.parse(at).toUtc(), id: id);
  }
  throw const FormatException('Invalid tag evidence cursor');
}
