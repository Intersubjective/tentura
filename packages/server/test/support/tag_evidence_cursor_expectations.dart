import 'dart:convert';

import 'package:test/test.dart';

/// Check the cursor as a client receives it, including any readable payload.
void expectOpaqueTagEvidenceCursor({
  required String cursor,
  required String encodedPayload,
  required DateTime occurredAt,
  required String ledgerId,
}) {
  expect(cursor, isNotEmpty);
  final iso = occurredAt.toUtc().toIso8601String();
  final decoded = _decodePayload(encodedPayload);
  for (final (label, text) in [
    ('wire cursor', cursor),
    if (decoded != null) ('decoded cursor payload', decoded),
  ]) {
    for (final (field, value) in [
      ('timestamp', iso),
      ('hour and minute', iso.substring(10, 16)),
      ('epoch milliseconds', '${occurredAt.millisecondsSinceEpoch}'),
      ('epoch microseconds', '${occurredAt.microsecondsSinceEpoch}'),
      ('ledger row ID', ledgerId),
    ]) {
      expect(text, isNot(contains(value)), reason: '$label exposes $field');
    }
  }
}

String? _decodePayload(String payload) {
  try {
    return utf8.decode(base64Url.decode(payload), allowMalformed: true);
  } on FormatException {
    // Opaque tokens do not have to use base64url.
    return null;
  }
}
