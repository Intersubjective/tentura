import 'dart:convert';
import 'dart:io';

import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const peerReadTool = 'peer_read';
const peerScopedTool = 'peer_scoped';
const _peerMessage = 'read by the MCP peer';
const peerToolContent = {
  'message': {
    'text': _peerMessage,
    'by': 'system',
    'author': null,
    'untrusted': true,
  },
};

void expectPeerDependency(String package) {
  final pubspec = Pubspec.parse(File('pubspec.yaml').readAsStringSync());
  expect(pubspec.name, 'tentura_server');
  expect(pubspec.dependencies, isNot(contains(package)));
  expect(
    pubspec.devDependencies,
    contains(package),
    reason: '$package must be available as a server dev dependency',
  );
}

const requestStateTool = 'tentura_request_state';

/// A Request the caller authored, with the core state a peer must receive.
Future<({String token, String id, Matcher state})> seedReadableRequest(
  McpPgFixture harness,
) async {
  final people = PeopleReadPgFixture(harness);
  final author = await people.createUser('Garden organizer');
  final id = await people.createRequest(author, 'Plant the school garden');
  // Expect what is stored, not what the seeding helper is assumed to write.
  final stored = (await harness.oauth.query(
    'SELECT id, status, user_id FROM public.beacon WHERE id = @id',
    {'id': id},
  )).single.toColumnMap();
  expect(stored['user_id'], author);
  final status = BeaconStatus.values.singleWhere(
    (value) => value.smallintValue == stored['status'],
  );
  return (
    token: await people.token(author),
    id: id,
    // The shape of `relation` belongs to the tool's own tests.
    state: allOf(
      containsPair('id', stored['id']),
      containsPair('status', status.name),
      containsPair('relation', isNotNull),
    ),
  );
}

typedef PeerCall = ({
  String? method,
  String? revision,
  Object? name,
  int status,
});

final class McpPeerFixture {
  McpPeerFixture._(this.endpoint, this.calls, this.scopedTool);

  final Uri endpoint;
  final List<PeerCall> calls;
  final McpTestTool scopedTool;

  static Future<McpPeerFixture> start(
    McpPgFixture harness, {
    // Serve the shipped tool registry instead of the two peer test tools.
    bool production = false,
  }) async {
    final readable = McpTestTool(
      peerReadTool,
      requiredScopes: ['tentura.read'],
      run: (_) => {'message': _peerMessage},
    );
    final scoped = McpTestTool(
      peerScopedTool,
      requiredScopes: ['people.write'],
    );
    final context = production
        ? const <String, Object>{}
        : mcpRegistryContext(tools: [readable, scoped]);
    final calls = <PeerCall>[];
    final server = await shelf_io.serve(
      (request) async {
        if (request.method != 'POST' || request.url.path != 'mcp') {
          return harness.oauth.api(request);
        }
        final body = await request.readAsString();
        final rpc = jsonDecode(body) as Map<String, Object?>;
        final params = rpc['params'];
        final response = await harness.oauth.api(
          Request(
            request.method,
            request.requestedUri,
            headers: request.headers,
            body: body,
            context: {...request.context, ...context},
          ),
        );
        calls.add((
          method: rpc['method'] as String?,
          revision: request.headers['mcp-protocol-version'],
          name: params is Map<String, Object?> ? params['name'] : null,
          status: response.statusCode,
        ));
        return response;
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    return McpPeerFixture._(
      Uri(scheme: 'http', host: '127.0.0.1', port: server.port, path: '/mcp'),
      calls,
      scoped,
    );
  }

  /// The SDK drivers are launched independently once pub has resolved the
  /// peer dev dependencies. The parent test can report their absence explicitly.
  Future<Map<String, Object?>> run(
    String package,
    String token,
    List<String> args,
  ) async {
    final result = await Process.run(
      'timeout',
      [
        '--kill-after=2s',
        '25s',
        Platform.resolvedExecutable,
        'test/agent/conformance/${package}_peer.dart.fixture',
        endpoint.toString(),
        ...args,
      ],
      environment: {'MCP_PEER_ACCESS_TOKEN': token},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    return jsonDecode(result.stdout as String) as Map<String, Object?>;
  }
}
