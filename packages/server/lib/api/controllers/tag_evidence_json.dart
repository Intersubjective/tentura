import 'dart:convert';

import 'package:tentura_server/domain/port/capability_tag_evidence_port.dart';
import 'package:tentura_server/domain/util/sealed_payload.dart';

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

/// Keeps the exact keyset position private while preserving timestamp ties.
final class TagEvidenceCursorCodec {
  TagEvidenceCursorCodec(List<int> secret)
    : _cipher = SealedPayload(secret, purpose: 'tag-evidence-cursor-v1');

  final SealedPayload _cipher;

  String encode(TagEvidenceCursor cursor, {required String scope}) =>
      base64Url.encode(
        _cipher.seal(
          scope,
          jsonEncode([cursor.occurredAt.toIso8601String(), cursor.id]),
        ),
      );

  TagEvidenceCursor decode(String token, {required String scope}) {
    const invalid = FormatException('Invalid tag evidence cursor');
    if (token.length > 512) throw invalid;
    try {
      final sealed = base64Url.decode(token);
      if (base64Url.encode(sealed) != token) throw invalid;
      if (_cipher.open(scope, sealed) case final String payload) {
        if (jsonDecode(payload) case [
          final String at,
          final String id,
        ] when id.isNotEmpty && id.length <= 256) {
          return (occurredAt: DateTime.parse(at).toUtc(), id: id);
        }
      }
    } on FormatException {
      throw invalid;
    }
    throw invalid;
  }
}
