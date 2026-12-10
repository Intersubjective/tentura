@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_pg_fixture.dart';
import 'agent_grants_pg_fixture.dart';

Future<void> main() {
  final read = McpTestMethod('test/read', requiredScopes: [readScope]);
  final trust = McpTestMethod('test/trust', requiredScopes: [trustScope]);

  return registerGrantTests('grant_update', (fixture) {
    test(
      'every listed grant has a version that changes after an owner edit',
      () async {
        final harness = fixture();
        final id = await harness.seedGrant();
        final otherId = await harness.seedGrant();
        final jwt = await harness.humanJwt();
        final grants = await harness.grants(jwt);
        expect(
          grants.map((grant) => grant['id']),
          unorderedEquals([id, otherId]),
        );
        final versions = {
          for (final grant in grants) grant['id']: versionOf(grant),
        };

        await harness.expectMutationSuccess(
          jwt,
          updateGrant(id, [readScope], version: versions[id], budget: 50),
          'agentGrantUpdate',
        );

        expect(await harness.grantVersion(jwt, id), isNot(versions[id]));
        expect(await harness.grantVersion(jwt, otherId), versions[otherId]);
      },
    );

    test(
      'an edit with the current version applies the submitted scopes and policy',
      () async {
        final harness = fixture();
        final id = await harness.seedGrant(
          scopes: [readScope, trustScope],
          policy: const {
            'confirm_mode': 'negative_only',
            'admission_mode': 'known_only',
            'daily_outward_budget': 17,
          },
        );
        final jwt = await harness.humanJwt();
        final version = await harness.grantVersion(jwt, id);

        await harness.expectMutationSuccess(
          jwt,
          updateGrant(
            id,
            [readScope],
            version: version,
            confirmMode: AgentConfirmMode.allOutward,
          ),
          'agentGrantUpdate',
        );

        final grant = await harness.grantFor(jwt, id);
        expect(grant['scopes'], [readScope]);
        expect(grant['policy'], {
          'confirmMode': 'all_outward',
          'admissionMode': 'any',
          'dailyOutwardBudget': 200,
        });
      },
    );

    test(
      'an edit without a version is refused without modifying the grant',
      () async {
        final harness = fixture();
        final id = await harness.seedGrant();
        final jwt = await harness.humanJwt();
        final before = await harness.storedGrant(id);

        await harness.expectMutationRefused(
          jwt,
          updateGrant(id, [readScope], version: null, budget: 50),
        );
        expect(await harness.storedGrant(id), before);
      },
    );

    test('refuses to add a supported scope without consent', () async {
      final harness = fixture();
      final tokens = await harness.issueGrant(scopes: [readScope]);
      final id = await harness.grantId(tokens);
      final jwt = await harness.humanJwt();
      final before = await harness.storedGrant(id);
      final version = await harness.grantVersion(jwt, id);

      await harness.expectMutationRefused(
        jwt,
        updateGrant(id, [readScope, trustScope], version: version),
      );
      expect(await harness.storedGrant(id), before);

      // A schema error from an unimplemented operation cannot count as denial.
      await harness.expectMutationSuccess(
        jwt,
        updateGrant(id, [readScope], version: version),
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

        final version = await harness.grantVersion(jwt, id);
        await harness.expectMutationSuccess(
          jwt,
          updateGrant(id, [readScope], version: version),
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
            updateGrant(
              id,
              [readScope],
              version: await harness.grantVersion(jwt, id),
              budget: budget,
            ),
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
