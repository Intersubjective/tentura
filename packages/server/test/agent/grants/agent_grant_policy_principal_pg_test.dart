@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';

import '../mcp/mcp_pg_fixture.dart';

import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_policy', (fixture) {
  test(
    'resolving an existing bearer reflects confirmation changes in both directions',
    () async {
      final harness = fixture();
      final tokens = await harness.issueGrant(scopes: [readScope]);
      final id = await harness.grantId(tokens);
      final jwt = await harness.humanJwt();

      final initial = await _resolveBearer(harness, tokens.access);
      expect(initial.grantId, id);
      expect(initial.policy.confirmMode, AgentConfirmMode.allOutward);

      for (final confirm in [
        AgentConfirmMode.negativeOnly,
        AgentConfirmMode.none,
        AgentConfirmMode.negativeOnly,
      ]) {
        await harness.expectMutationSuccess(
          jwt,
          updateGrant(
            id,
            [readScope],
            version: await harness.grantVersion(jwt, id),
            confirmMode: confirm,
          ),
          'agentGrantUpdate',
        );
        final principal = await _resolveBearer(harness, tokens.access);
        expect(principal.grantId, id);
        expect(principal.policy.confirmMode, confirm);
      }
    },
  );

  test(
    'resolving an existing bearer reflects admission changes in both directions',
    () async {
      final harness = fixture();
      final tokens = await harness.issueGrant(scopes: [readScope]);
      final id = await harness.grantId(tokens);
      final jwt = await harness.humanJwt();

      final initial = await _resolveBearer(harness, tokens.access);
      expect(initial.grantId, id);
      expect(initial.policy.admissionMode, AgentAdmissionMode.knownOnly);

      for (final admission in [
        AgentAdmissionMode.any,
        AgentAdmissionMode.off,
        AgentAdmissionMode.any,
      ]) {
        await harness.expectMutationSuccess(
          jwt,
          updateGrant(
            id,
            [readScope],
            version: await harness.grantVersion(jwt, id),
            admissionMode: admission,
          ),
          'agentGrantUpdate',
        );
        final principal = await _resolveBearer(harness, tokens.access);
        expect(principal.grantId, id);
        expect(principal.policy.admissionMode, admission);
      }
    },
  );
});

// The stub dispatch seam exposes effective scopes. Inspect policy at the
// production bearer resolver because no current MCP method exposes it.
Future<AgentPrincipal> _resolveBearer(
  McpPgFixture harness,
  String access,
) async {
  final repository = getIt<AgentAuthRepositoryPort>();
  final resource = await AgentResourceRegistry(repository).resolve(
    Uri.parse(harness.oauth.resource),
  );
  expect(resource, isNotNull);
  final principal = await AgentBearerCase(
    repository,
  ).resolve(access, resource!);
  expect(principal, isNotNull);
  return principal!;
}
