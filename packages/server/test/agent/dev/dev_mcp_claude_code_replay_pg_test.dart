@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const _capture = 'test/agent/dev/fixtures/claude_code_capture.json';

Future<void> main() => DevPuppetPgFixture.register('claude_replay', (_) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test('replays the recorded Claude Code exchange on the QA route', () async {
    final capture = requireJsonMap(
      jsonDecode(await File(_capture).readAsString()),
    );
    expect(capture['protocolRevision'], '2026-07-28');
    final recordedExchanges = capture['exchanges'];
    if (recordedExchanges is! List<Object?>) {
      fail('Expected an exchanges array in $_capture');
    }
    final exchanges = recordedExchanges.map(requireJsonMap);
    expect(exchanges.map((entry) => entry['method']), [
      'server/discover',
      'tools/list',
      'tools/call',
    ]);
    final actor = await createDevUser(router, 'claude-replay', 'actor');

    for (final exchange in exchanges) {
      final request = requireJsonMap(exchange['request']);
      final body = requireJsonMap(request['body']);
      final method = body['method'];
      expect(method, exchange['method']);
      final headers = Map<String, String>.from(
        requireJsonMap(request['headers']),
      );
      // This capture was made on public /mcp. On /_qa/mcp the bearer is the
      // dev operator and the guide call needs an explicit puppet principal.
      headers['Authorization'] = 'Bearer $devMcpToken';
      if (method == 'tools/call') {
        final params = requireJsonMap(body['params']);
        final args = requireJsonMap(params['arguments']);
        expect(args, isNot(contains('act_as')), reason: 'public MCP capture');
        args['act_as'] = actor;
      }
      final reply = await router.client
          .post(
            router.url.resolve(devMcpPath),
            headers: headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));

      final recorded = requireJsonMap(exchange['response']);
      final expected = requireJsonMap(recorded['body']);
      final reason = '$method: ${reply.body}';
      expect(reply.statusCode, recorded['status'], reason: reason);
      final actual = requireJsonMap(jsonDecode(reply.body));
      expect(actual['jsonrpc'], expected['jsonrpc'], reason: reason);
      expect(actual['id'], expected['id'], reason: reason);
      expect(
        actual.containsKey('error'),
        expected.containsKey('error'),
        reason: reason,
      );
      expect(
        actual.containsKey('result'),
        expected.containsKey('result'),
        reason: reason,
      );
      if (expected.containsKey('error')) {
        expect(
          requireJsonMap(actual['error'])['code'],
          requireJsonMap(expected['error'])['code'],
          reason: reason,
        );
      } else {
        final result = requireJsonMap(actual['result']);
        expect(
          result.keys,
          unorderedEquals([
            ...requireJsonMap(expected['result']).keys,
            // SD.5 adds an operator briefing to QA discovery only.
            if (method == 'server/discover') 'instructions',
          ]),
          reason: reason,
        );
      }
    }
  });
});
