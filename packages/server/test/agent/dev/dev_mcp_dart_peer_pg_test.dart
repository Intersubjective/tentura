@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const _peopleList = 'tentura_people_list';

Future<void> main() => DevPuppetPgFixture.register('dart_peer', (_) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  for (final (revision, protocol, run) in [
    (legacyRevision, McpProtocol.legacy, 'dart-peer-legacy'),
    (currentRevision, McpProtocol.require2026, 'dart-peer-current'),
  ]) {
    test(
      'mcp_dart reads the inviter as the invited puppet on $revision',
      () async {
        final calls = <({Object? method, String? revision, Object? name})>[];
        // Record the actual SDK requests at the receiving end and forward them
        // unchanged to the real router, not to an MCP test double.
        final relay = await shelf_io.serve(
          (request) async {
            if (request.requestedUri.path != devMcpPath) {
              return Response.notFound(null);
            }
            if (request.method != 'POST') {
              return Response(405, headers: {'allow': 'POST'});
            }
            final body = await request.readAsString();
            final rpc = requireJsonMap(jsonDecode(body));
            final params = rpc['params'];
            calls.add((
              method: rpc['method'],
              revision: request.headers['mcp-protocol-version'],
              name: params is Map<String, Object?> ? params['name'] : null,
            ));
            final reply = await router.client.post(
              router.url.resolve(devMcpPath),
              headers: {...request.headers}
                ..remove('host')
                ..remove('connection')
                ..remove('transfer-encoding')
                ..remove('content-length'),
              body: body,
            );
            return Response(
              reply.statusCode,
              headers: {...reply.headers}
                ..remove('connection')
                ..remove('transfer-encoding')
                ..remove('content-length')
                ..remove('content-encoding'),
              body: reply.bodyBytes,
            );
          },
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => relay.close(force: true));
        final client = McpClient(
          const Implementation(name: 'Tentura QA peer', version: '1.0'),
          options: McpClientOptions(protocol: protocol),
        );
        addTearDown(client.close);
        await client.connect(
          StreamableHttpClientTransport(
            router.url.replace(port: relay.port, path: devMcpPath),
            opts: const StreamableHttpClientTransportOptions(
              requestInit: {
                'headers': {'Authorization': 'Bearer $devMcpToken'},
              },
            ),
          ),
        );
        expect(client.getProtocolVersion(), revision);
        final tools = (await client.listTools()).tools;
        expect(
          tools.map((tool) => tool.name),
          containsAll([devUserCreateTool, _peopleList]),
        );

        Future<String> create(String key, {String? inviter}) async => devUserId(
          await _call(client, devUserCreateTool, {
            'run_id': run,
            'key': key,
            'display_name': 'Peer $key',
            'invited_by': ?inviter,
          }),
        );
        final a = await create('a');
        final b = await create('b', inviter: a);
        expect(b, isNot(a));
        final output = await _call(client, _peopleList, {'act_as': b});
        expect(
          output['people'],
          contains(
            isA<Map<String, Object?>>().having(
              (person) => person['id'],
              'id',
              a,
            ),
          ),
        );

        expect(
          calls.where((call) => call.method == 'initialize'),
          hasLength(protocol == McpProtocol.legacy ? 1 : 0),
        );
        expect(
          calls.where(
            (call) =>
                call.method == 'tools/list' || call.method == 'tools/call',
          ),
          [
            (method: 'tools/list', revision: revision, name: null),
            (method: 'tools/call', revision: revision, name: devUserCreateTool),
            (method: 'tools/call', revision: revision, name: devUserCreateTool),
            (method: 'tools/call', revision: revision, name: _peopleList),
          ],
        );
      },
    );
  }
});

Future<Map<String, Object?>> _call(
  McpClient client,
  String name,
  Map<String, Object?> arguments,
) async {
  final result = await client.callTool(
    CallToolRequest(name: name, arguments: arguments),
  );
  expect(result.isError, isFalse, reason: '$name: ${result.structuredContent}');
  return requireJsonMap(result.structuredContent);
}
