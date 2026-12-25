import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_tool_call.dart';

void main() {
  test('rate_limited errors omit structuredContent but keep JSON text', () {
    final result = McpToolCall.rateLimited(42);
    expect(result['isError'], isTrue);
    expect(result.containsKey('structuredContent'), isFalse);
    final text = ((result['content'] as List).first
        as Map<String, Object?>)['text']! as String;
    final body = jsonDecode(text) as Map<String, Object?>;
    expect(body['code'], 'rate_limited');
    expect(body['retry_after_seconds'], 42);
  });
}