import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_coverage_fixture.dart';

// Refusal assertions checked against the documented closed reason-code set
// in docs/plans/mcp-coverage.json: a test importing them reads repo files.

/// Asserts a tool-call refusal with [code] and returns its structured
/// content. The code must belong to the documented closed reason-code set.
Map<String, Object?> expectMcpRefusal(http.Response response, String code) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final structured = result['structuredContent'];
  final details = structured is Map<String, Object?>
      ? structured
      : jsonDecode(
              ((result['content'] as List).first
                      as Map<String, Object?>)['text']!
                  as String,
            )
            as Map<String, Object?>;
  expect(details, containsPair('code', code), reason: response.body);
  expect(
    documentedReasonCodes(readInventory()),
    contains(code),
    reason: 'Reason code $code is not in the documented closed set',
  );
  return details;
}

/// Passes [response] through after checking that, when it is a tool-call
/// refusal carrying a reason code, the code belongs to the documented closed
/// set. Use it on every tool call so codes built at runtime are covered.
http.Response expectDocumentedCode(http.Response response) {
  if (response.statusCode != 200) return response;
  final body = jsonDecode(response.body);
  if (body case {
    'result': {'isError': true, 'content': final List<dynamic> content},
  }) {
    final Object? code = switch (body['result']) {
      {'structuredContent': {'code': final Object c}} => c,
      _ => (jsonDecode(
                  (content.first as Map)['text'] as String,
                )
                as Map)['code'],
    };
    if (code == null) return response;
    expect(
      documentedReasonCodes(readInventory()),
      contains(code),
      reason:
          'Refusal code $code is not in the documented closed set: '
          '${response.body}',
    );
  }
  return response;
}
