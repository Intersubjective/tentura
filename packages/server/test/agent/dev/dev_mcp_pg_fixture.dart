import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'dev_puppet_pg_fixture.dart';

const devMcpPath = '/_qa/mcp';
const devMcpToken = 'dev-mcp-fixture-token-0123456789';

Future<({String user, String grant})> addMcpPuppet(
  DevPuppetPgFixture puppets,
  String key,
) async {
  final user = await puppets.createUser();
  await puppets.createPuppet(user, 'mcp-transport-test', key);
  return (user: user, grant: await puppets.grantId(user));
}

final class DevMcpRouterFixture {
  DevMcpRouterFixture._(this.client, this.url, this.startupErrors);

  final http.Client client;
  final Uri url;
  final List<String> startupErrors;

  McpProbe get production => McpProbe(client, url);

  static Future<DevMcpRouterFixture> start({
    String environment = 'dev',
    String? enabled = 'true',
    String? token = devMcpToken,
    String registry = 'standard',
    String? publicOrigin,
    String? contactMatchHmacKeys,
    bool needInvite = false,
    String? qaAuthToken,
    bool? qaAuthEnabled,
  }) async {
    final env = getIt<Env>();
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['test/agent/dev/dev_mcp_router_process.dart', registry],
      includeParentEnvironment: false,
      environment: {
        'ENVIRONMENT': environment,
        if (qaAuthEnabled ?? (qaAuthToken != null)) 'QA_AUTH_ENABLED': 'true',
        'QA_AUTH_TOKEN': ?qaAuthToken,
        'QA_SIMPLE_LOGIN_MODE': 'false',
        if (needInvite) 'NEED_INVITE': 'true',
        'DEV_MCP_ENABLED': ?enabled,
        'DEV_MCP_TOKEN': ?token,
        'AGENT_API_ENABLED': 'true',
        'SERVER_NAME': env.serverUri.origin,
        'TEST_MCP_PUBLIC_ORIGIN': ?publicOrigin,
        'IMAGE_SERVER': env.serverUri.origin,
        'GENEALOGY_NODE_KEY_SECRET': 'agent-client-test',
        'CONTACT_MATCH_HMAC_KEYS': ?contactMatchHmacKeys,
        'POSTGRES_HOST': env.pgHost,
        'POSTGRES_PORT': '${env.pgPort}',
        'POSTGRES_DBNAME': env.pgDatabase,
        'POSTGRES_USERNAME': env.pgUsername,
        'POSTGRES_PASSWORD': env.pgPassword,
        'POSTGRES_MAXCONN': '1',
      },
    );
    final client = http.Client();
    final ready = Completer<Uri>();
    final output = StringBuffer();
    final errors = <String>[];
    final listening = RegExp(r'^Test router ready: (\d+)$');
    final drained = Future.wait([
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            output.writeln(line);
            if (ready.isCompleted) return;
            if (line.startsWith('SEVERE: ') || line.startsWith('SHOUT: ')) {
              errors.add(line);
            }
            final match = listening.firstMatch(line);
            if (match != null) {
              ready.complete(Uri.parse('http://127.0.0.1:${match[1]}'));
            }
          }),
      process.stderr.transform(utf8.decoder).forEach(output.write),
    ]);
    addTearDown(() async {
      client.close();
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(const Duration(seconds: 5));
      await drained.timeout(const Duration(seconds: 5));
    });
    final url =
        await Future.any([
          ready.future,
          process.exitCode.then((code) async {
            await drained;
            fail(
              'MCP test router exited before listening (exit $code).\n$output',
            );
          }),
        ]).timeout(
          const Duration(seconds: 45),
          onTimeout: () =>
              fail('MCP test router did not start listening.\n$output'),
        );
    return DevMcpRouterFixture._(client, url, List.unmodifiable(errors));
  }

  Future<http.Response> initialize({
    String? token = devMcpToken,
    Map<String, String>? query,
  }) => post(
    'initialize',
    token: token,
    query: query,
    params: const {
      'protocolVersion': legacyRevision,
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'QA MCP fixture', 'version': '1.0'},
    },
  );

  Future<http.Response> call(
    String name,
    Map<String, Object?> arguments, {
    String revision = legacyRevision,
    Map<String, Object?> capabilities = const {},
  }) => post(
    'tools/call',
    revision: revision,
    name: name,
    params: {
      'name': name,
      'arguments': arguments,
      if (revision == currentRevision)
        '_meta': {
          'io.modelcontextprotocol/protocolVersion': revision,
          'io.modelcontextprotocol/clientCapabilities': capabilities,
        },
    },
  );

  Future<http.Response> post(
    String method, {
    String? token = devMcpToken,
    Map<String, Object?>? params,
    Map<String, String>? query,
    String revision = legacyRevision,
    String? name,
  }) => client
      .post(
        url.resolve(devMcpPath).replace(queryParameters: query),
        headers: {
          'content-type': 'application/json',
          'accept': 'application/json, text/event-stream',
          if (token != null) 'authorization': 'Bearer $token',
          'mcp-protocol-version': revision,
          if (revision == currentRevision) ...{
            'mcp-method': method,
            'mcp-name': ?name,
          },
        },
        body: jsonEncode({
          'jsonrpc': '2.0',
          'id': probeId,
          'method': method,
          'params': ?params,
        }),
      )
      .timeout(const Duration(seconds: 20));
}

void expectDevMcpInitialized(http.Response response) {
  expect(response.statusCode, 200, reason: response.body);
  final result = requireResult(response);
  expect(result['protocolVersion'], legacyRevision);
  expect(result['capabilities'], contains('tools'));
}
