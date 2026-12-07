@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  final echo = McpTestTool(
    'tentura_test_echo',
    requiredScopes: ['people.write'],
    inputSchema: const {
      'type': 'object',
      'properties': {
        'text': {'type': 'string'},
      },
      'required': ['text'],
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'echoed': {'type': 'string'},
      },
      'required': ['echoed'],
    },
    run: (arguments) => {'echoed': arguments['text']},
  );
  const requiredScopes = ['people.write', 'trust.write'];
  final scoped = McpTestTool(
    'tentura_test_scoped',
    requiredScopes: requiredScopes,
    readOnlyHint: false,
  );

  return McpPgFixture.register(
    'tools_call',
    (fixture) {
      setUp(() {
        echo.invocations = 0;
        scoped.invocations = 0;
      });

      test(
        'invokes a listed tool once and returns its structured output',
        () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: ['people.write'])).access;
          final list = await listMcpTools(harness.probe, token);
          final response = await harness.probe.post(
            'tools/call',
            token: token,
            revision: '2025-11-25',
            params: {
              'name': echo.name,
              'arguments': {'text': 'MCP test payload'},
            },
          );
          final result = requireResult(response);
          expect(echo.invocations, 1);
          expect(result['structuredContent'], {'echoed': 'MCP test payload'});
          expect(result['content'], isA<List<Object?>>());
          expect(listedMcpToolNames(list), contains(echo.name));
        },
      );

      test('returns invalid params for an unregistered tool name', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'tools/call',
          token: (await harness.issue()).access,
          revision: '2025-11-25',
          params: const {
            'name': 'missing_tool',
            'arguments': <String, Object?>{},
          },
        );
        expectMcpError(response, -32602);
        expect(echo.invocations, 0);
        expect(scoped.invocations, 0);
      });

      test(
        'challenges for exactly the tool scopes before invoking it',
        () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: ['people.write'])).access;
          final denied = await harness.probe.post(
            'tools/call',
            token: token,
            revision: '2025-11-25',
            params: {'name': scoped.name, 'arguments': <String, Object?>{}},
          );
          expect(scoped.invocations, 0);
          expect(denied.statusCode, 403, reason: denied.body);
          final challenge = denied.headers['www-authenticate'] ?? '';
          final bearer = RegExp(r'^Bearer\s+', caseSensitive: false);
          expect(challenge, matches(bearer));
          final parameters = challenge.replaceFirst(bearer, '');
          expect(
            parameters,
            matches(
              RegExp(r'(?:^|,)\s*error\s*=\s*"insufficient_scope"\s*(?=,|$)'),
            ),
          );
          final scope = RegExp(
            r'(?:^|,)\s*scope\s*=\s*"([^"]*)"\s*(?=,|$)',
          ).firstMatch(parameters)?.group(1);
          expect(scope?.split(' '), unorderedEquals(requiredScopes));
          requireNoRpcResult(denied);
        },
      );
    },
    requestContext: mcpRegistryContext(tools: [echo, scoped]),
  );
}
