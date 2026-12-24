@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../mcp/mcp_pg_fixture.dart';
import 'mcp_peer_fixture.dart';

const _revision = '2026-07-28';

Future<void> main() => McpPgFixture.register('dart_mcp_peer', (fixture) {
  test('dart_mcp lists and calls a tool without initializing', () async {
    expectPeerDependency('dart_mcp');
    final harness = fixture();
    final peer = await McpPeerFixture.start(harness);
    final issued = await harness.issue();
    final result = await peer.run('dart_mcp', issued.access, [
      peerReadTool,
      'allow',
    ]);

    expect(result['listed'], contains(peerReadTool));
    expect(result['content'], peerToolContent);
    expect(peer.calls.map((call) => call.method), ['tools/list', 'tools/call']);
    expect(peer.calls.map((call) => call.revision), everyElement(_revision));
    expect(peer.calls.last.name, peerReadTool);
    expect(peer.calls.last.status, 200);
  });

  test('dart_mcp reads a Request through the production tools', () async {
    final harness = fixture();
    final request = await seedReadableRequest(harness);
    final peer = await McpPeerFixture.start(harness, production: true);
    final result = await peer.run('dart_mcp', request.token, [
      requestStateTool,
      'allow',
      jsonEncode({'request_id': request.id}),
    ]);

    expect(result['listed'], contains(requestStateTool));
    expect(result['listed'], isNot(contains(peerReadTool)));
    expect(result['content'], request.state);
    expect(peer.calls.map((call) => call.revision), everyElement(_revision));
  });

  test(
    'dart_mcp surfaces a call error when the grant lacks the tool scope',
    () async {
      expectPeerDependency('dart_mcp');
      final harness = fixture();
      final peer = await McpPeerFixture.start(harness);
      final issued = await harness.issue(scopes: ['tentura.read']);
      final result = await peer.run('dart_mcp', issued.access, [
        peerScopedTool,
        'deny',
      ]);

      expect(result['listed'], contains(peerReadTool));
      expect(result['listed'], isNot(contains(peerScopedTool)));
      expect(result['error'], contains('403'));
      expect(result, isNot(contains('content')));
      expect(peer.calls.map((call) => call.method), [
        'tools/list',
        'tools/call',
      ]);
      expect(peer.calls.map((call) => call.revision), everyElement(_revision));
      expect(peer.calls.last.name, peerScopedTool);
      expect(peer.calls.last.status, 403);
      expect(peer.scopedTool.invocations, 0);
    },
  );
});
