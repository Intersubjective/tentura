@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_pg_fixture.dart';
import 'agent_grants_pg_fixture.dart';

Future<void> main() {
  final read = McpTestMethod('test/read', requiredScopes: [readScope]);
  final trust = McpTestMethod('test/trust', requiredScopes: [trustScope]);

  return registerGrantTests('grant_update', (fixture) {
    test('refuses to add a supported scope without consent', () async {
      final harness = fixture();
      final tokens = await harness.issueGrant(scopes: [readScope]);
      final id = await harness.grantId(tokens);
      final jwt = await harness.humanJwt();
      final before = await harness.storedGrant(id);

      await harness.expectMutationRefused(
        jwt,
        updateGrant(id, [readScope, trustScope]),
      );
      expect(await harness.storedGrant(id), before);

      // A schema error from an unimplemented operation cannot count as denial.
      await harness.expectMutationSuccess(
        jwt,
        updateGrant(id, [readScope]),
        'agentGrantUpdate',
      );
    });

    test(
      'narrowing a grant removes its scope from the list and the existing MCP token',
      () async {
        final harness = fixture();
        final tokens = await harness.issueGrant(
          scopes: [readScope, trustScope],
        );
        final id = await harness.grantId(tokens);
        final jwt = await harness.humanJwt();
        expect(
          requireResult(
            await harness.probe.post(trust.name, token: tokens.access),
          ),
          containsPair('performed', true),
        );

        await harness.expectMutationSuccess(
          jwt,
          updateGrant(id, [readScope]),
          'agentGrantUpdate',
        );

        final grant = (await harness.grants(jwt)).single;
        expect(grant['id'], id);
        expect(grant['scopes'], [readScope]);
        final denied = await harness.probe.post(
          trust.name,
          token: tokens.access,
        );
        expect(denied.statusCode, 403);
        expect(
          denied.headers['www-authenticate'],
          contains('insufficient_scope'),
        );
        requireNoRpcResult(denied);
        final readHarness = McpPgFixture(
          harness.oauth,
          requestContext: read.requestContext,
        );
        expect(
          requireResult(
            await readHarness.probe.post(read.name, token: tokens.access),
          ),
          containsPair('performed', true),
        );
      },
    );

    test(
      'round-trips numeric and unlimited daily budgets through the grant list',
      () async {
        final harness = fixture();
        final tokens = await harness.issueGrant(scopes: [readScope]);
        final id = await harness.grantId(tokens);
        final jwt = await harness.humanJwt();

        for (final budget in [50, null, 200]) {
          await harness.expectMutationSuccess(
            jwt,
            updateGrant(id, [readScope], budget: budget),
            'agentGrantUpdate',
          );
          final grant = (await harness.grants(jwt)).single;
          expect(grant['id'], id);
          expect(grant['policy'], containsPair('dailyOutwardBudget', budget));
        }
      },
    );
  }, requestContext: trust.requestContext);
}
