import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_stub_controller.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';
import 'package:tentura_server/domain/util/oauth_secret.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/log_capture.dart';
import 'mcp_transport_fixture.dart';

const _accessToken = '-------------------------------------------';

void main() {
  test('logs only allowlisted MCP initialize metadata at info', () async {
    final capture = LogCapture('McpStubController');
    addTearDown(capture.cancel);
    const clientName = 'Matrix client\nsecond line';
    const bodySecret = 'private-body-value';
    final server = _server([]);
    final response = await server.post(
      'initialize',
      token: _accessToken,
      revision: currentRevision,
      params: const {
        'protocolVersion': '2025-06-18',
        'clientInfo': {
          'name': clientName,
          'version': '2.1',
          'secret': bodySecret,
        },
        'capabilities': {
          'elicitation': {
            'form': {'secret': bodySecret},
            'url': <String, Object?>{},
          },
        },
        'secret': bodySecret,
      },
    );
    final result = requireResult(response);
    expect(result['protocolVersion'], legacyRevision);
    expect(capture.records, hasLength(1));
    final record = capture.records.single;
    expect(record.level, Level.INFO);
    expect(record.message, isNot(contains('\n')));
    expect(record.message, startsWith('MCP initialize '));
    expect(jsonDecode(record.message.substring('MCP initialize '.length)), {
      'requestedProtocolVersion': '2025-06-18',
      'headerProtocolVersion': currentRevision,
      'clientName': clientName,
      'clientVersion': '2.1',
      'elicitation': {'form': true, 'url': true},
      'oauthClientId': 'client',
      'respondedProtocolVersion': result['protocolVersion'],
    });
    expect(logRecordText(record), isNot(contains(_accessToken)));
    expect(logRecordText(record), isNot(contains(bodySecret)));
    expect(logRecordText(record), isNot(contains('Utest')));

    requireResult(await server.post('ping', token: _accessToken));
    expect(capture.records, hasLength(1));
  });

  test(
    'lists tools in the same order across calls and server instances',
    () async {
      const names = ['tentura_test_z', 'tentura_test_a', 'tentura_test_m'];
      final first = _server(names.map(McpTestTool.new));
      final second = _server(names.reversed.map(McpTestTool.new));
      final responses = [
        await listMcpTools(first, _accessToken),
        await listMcpTools(first, _accessToken),
        await listMcpTools(second, _accessToken),
        await listMcpTools(second, _accessToken),
      ];
      final expected = listedMcpToolNames(responses.first).toList();
      for (final name in names) {
        expect(expected.where((listed) => listed == name), hasLength(1));
      }
      for (final response in responses.skip(1)) {
        expect(listedMcpToolNames(response), orderedEquals(expected));
      }
    },
  );

  test('lists the registered tool title, schemas, and boolean hints', () async {
    final tool = McpTestTool(
      'tentura_test_remove',
      title: 'Remove the test entry',
      readOnlyHint: false,
      openWorldHint: true,
      destructiveHint: true,
      inputSchema: const {
        'type': 'object',
        'properties': {
          'entryId': {'type': 'string'},
        },
        'required': ['entryId'],
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          'removed': {'type': 'boolean'},
        },
        'required': ['removed'],
      },
    );
    final response = await listMcpTools(_server([tool]), _accessToken);
    final entries = listedMcpTools(
      response,
    ).where((entry) => entry['name'] == tool.name);
    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry['title'], tool.title);
    expect(entry['inputSchema'], tool.inputSchema);
    expect(entry['outputSchema'], tool.outputSchema);
    expect(
      entry['annotations'],
      allOf(
        containsPair('readOnlyHint', tool.readOnlyHint),
        containsPair('openWorldHint', tool.openWorldHint),
        containsPair('destructiveHint', tool.destructiveHint),
      ),
    );
    expect(tool.invocations, 0);
  });
}

McpProbe _server(Iterable<McpTestTool> tools) {
  final origin = Uri.parse('https://tentura.test');
  final resource = origin.resolve('/mcp');
  final repository = _TokenRepository(resource.toString());
  final controller = McpStubController(
    resource: resource,
    publicOrigin: origin,
    resources: AgentResourceRegistry(repository),
    bearer: AgentBearerCase(repository),
  );
  return createMcpProbe(
    controller.post,
    origin,
    requestContext: mcpRegistryContext(tools: tools),
  );
}

final class _TokenRepository extends Fake implements AgentAuthRepositoryPort {
  _TokenRepository(this.resource);

  final String resource;
  static const _scopes = ['tentura.read'];

  @override
  Future<OAuthResource?> readResource(String uri) async =>
      uri == resource ? (uri: uri, scopes: _scopes) : null;

  @override
  Future<AgentTokenLookup?> lookupByHash(String hash) async {
    if (hash != hashOAuthSecret(_accessToken)) return null;
    final now = DateTime.timestamp();
    return (
      user: const UserEntity(id: 'Utest'),
      effectiveScopes: _scopes,
      token: (
        hash: hash,
        familyId: 'family',
        kind: AgentTokenKind.access,
        expiresAt: now.add(const Duration(hours: 1)),
        rotatedTo: null,
        graceUntil: null,
        spentAt: null,
      ),
      family: (
        id: 'family',
        grantId: 'grant',
        resource: resource,
        scopes: _scopes,
      ),
      grant: (
        consent: (
          id: 'grant',
          userId: 'Utest',
          clientId: 'client',
          resource: resource,
          scopes: _scopes,
          label: 'Registry test client',
          termsVersion: '1',
          policy: (
            confirmMode: AgentConfirmMode.negativeOnly,
            admissionMode: AgentAdmissionMode.knownOnly,
            dailyOutwardBudget: null,
          ),
        ),
        version: 'test-grant-version',
        createdAt: now,
        lastUsedAt: null,
        revokedAt: null,
      ),
    );
  }

  @override
  Future<void> recordGrantUse(String grantId, DateTime at) async {}
}
