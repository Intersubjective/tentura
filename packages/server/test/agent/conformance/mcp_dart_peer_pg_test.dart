@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../mcp/mcp_pg_fixture.dart';
import 'mcp_peer_fixture.dart';

Future<void> main() => McpPgFixture.register('mcp_dart_peer', (fixture) {
  for (final (revision, legacy) in [
    ('2025-11-25', true),
    ('2026-07-28', false),
  ]) {
    test('mcp_dart lists and calls a tool over HTTP on $revision', () async {
      expectPeerDependency('mcp_dart');
      final harness = fixture();
      final peer = await McpPeerFixture.start(harness);
      final issued = await harness.issue();
      final result = await peer.run('mcp_dart', issued.access, [
        revision,
        peerReadTool,
      ]);

      expect(result['listed'], contains(peerReadTool));
      expect(result['content'], peerToolContent);
      expect(result['revision'], revision);
      expect(
        peer.calls.map((call) => call.method),
        containsAllInOrder([
          if (legacy) 'initialize',
          'tools/list',
          'tools/call',
        ]),
      );
      if (!legacy) {
        expect(
          peer.calls.map((call) => call.method),
          isNot(contains('initialize')),
        );
      }
      expect(
        peer.calls
            .where((call) => ['tools/list', 'tools/call'].contains(call.method))
            .map((call) => call.revision),
        [revision, revision],
      );
      expect(
        peer.calls.singleWhere((call) => call.method == 'tools/call').name,
        peerReadTool,
      );
    });

    test('mcp_dart reads a Request through the production tools on '
        '$revision', () async {
      final harness = fixture();
      final request = await seedReadableRequest(harness);
      final peer = await McpPeerFixture.start(harness, production: true);
      final result = await peer.run('mcp_dart', request.token, [
        revision,
        requestStateTool,
        jsonEncode({'request_id': request.id}),
      ]);

      expect(result['revision'], revision);
      expect(result['listed'], contains(requestStateTool));
      expect(result['listed'], isNot(contains(peerReadTool)));
      expect(result['content'], request.state);
    });
  }
});
