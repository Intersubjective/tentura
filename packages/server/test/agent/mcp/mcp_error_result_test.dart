import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_tool_call.dart';

import 'mcp_tool_error_fixture.dart';

void main() {
  test('a rate-limited call says when to retry, in its text only', () {
    expect(toolErrorDetails(McpToolCall.rateLimited(42)), {
      'code': 'rate_limited',
      'retry_after_seconds': 42,
    });
  });
}
