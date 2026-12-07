@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('methods', (fixture) {
  group('MCP stateless JSON-RPC', () {
    test('initializes the 2025 revision without issuing a session', () async {
      final harness = fixture();
      await harness.probe.initialize((await harness.issue()).access);
    });

    test('accepts initialized without a response body or session id', () async {
      final harness = fixture();
      final token = (await harness.issue()).access;
      final initialize = await harness.probe.sendInitialize(token);
      final response = await harness.probe.post(
        'notifications/initialized',
        token: token,
        revision: '2025-11-25',
        id: null,
      );
      expect(response.statusCode, 202);
      expect(response.body, isEmpty);
      expect(response.headers, isNot(contains('mcp-session-id')));
      expect(initialize.statusCode, 200);
      expect(initialize.headers, isNot(contains('mcp-session-id')));
    });

    test(
      'discovery advertises the 2026 revision and server capabilities',
      () async {
        final harness = fixture();
        await harness.probe.discover((await harness.issue()).access);
      },
    );

    test('answers ping with an empty result object', () async {
      final harness = fixture();
      await harness.probe.ping((await harness.issue()).access);
    });

    for (final (method, id) in [('tools/list', 42), ('foo/bar', 'unknown')]) {
      test(
        'returns method not found with the request id for $method',
        () async {
          final harness = fixture();
          final response = await harness.probe.post(
            method,
            token: (await harness.issue()).access,
            revision: '2025-11-25',
            id: id,
          );
          expect(response.statusCode, 200);
          final body = jsonDecode(response.body) as Map<String, Object?>;
          expect(body['jsonrpc'], '2.0');
          expect(body['id'], id);
          expect(body['error'], containsPair('code', -32601));
          expect(body, isNot(contains('result')));
        },
      );
    }

    test('rejects GET even with a valid token', () async {
      final harness = fixture();
      final token = (await harness.issue()).access;
      final response = await harness.probe.client.get(
        harness.probe.baseUrl.resolve('/mcp'),
        headers: {
          'authorization': 'Bearer $token',
          'accept': 'text/event-stream',
          'mcp-protocol-version': '2025-11-25',
        },
      );
      expect(response.statusCode, 405);
    });
  });
});
