@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('origin', (fixture) {
  group('MCP request origins', () {
    test('accepts a native client that sends no Origin', () async {
      final harness = fixture();
      await harness.probe.ping((await harness.issue()).access);
    });

    test('accepts the configured app origin', () async {
      final harness = fixture();
      await harness.probe.ping(
        (await harness.issue()).access,
        origin: harness.oauth.origin,
      );
    });

    test('refuses a client outside the origin allowlist', () async {
      final harness = fixture();
      final response = await harness.probe.post(
        'ping',
        token: (await harness.issue()).access,
        origin: 'https://evil.example',
        revision: '2025-11-25',
      );
      expect(response.statusCode, 403);
      requireNoRpcResult(response);
    });
  });
});
