import 'dart:convert';

import 'package:test/test.dart';

/// The machine-readable fields of a failed tool call, read from its text.
///
/// A tool error must carry no `structuredContent`: MCP clients validate it
/// against the tool's `outputSchema`, which describes successful results only,
/// and report -32602 instead of the refusal (#1593).
Map<String, Object?> toolErrorDetails(Map<String, Object?> result) {
  final reason = jsonEncode(result);
  expect(result['isError'], isTrue, reason: reason);
  expect(result, isNot(contains('structuredContent')), reason: reason);
  final part = (result['content']! as List<Object?>).single;
  expect(part, containsPair('type', 'text'), reason: reason);
  return jsonDecode((part! as Map<String, Object?>)['text']! as String)
      as Map<String, Object?>;
}

/// Whether [result] asks for a confirmation instead of performing the call.
bool asksConfirmation(Map<String, Object?>? result) =>
    result?['isError'] == true &&
    toolErrorDetails(result!)['code'] == 'confirmation_required';
