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
import 'mcp_transport_fixture.dart';

const _accessToken = '-------------------------------------------';

void main() {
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
