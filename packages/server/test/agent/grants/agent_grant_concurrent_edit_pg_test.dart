@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_pg_fixture.dart';
import 'agent_grants_pg_fixture.dart';

const _initialPolicy = {
  'confirmMode': 'negative_only',
  'admissionMode': 'any',
  'dailyOutwardBudget': 200,
};
const _confirmedPolicy = {
  'confirmMode': 'all_outward',
  'admissionMode': 'any',
  'dailyOutwardBudget': 200,
};

Future<void> main() {
  final read = McpTestMethod('test/read', requiredScopes: [readScope]);
  return registerGrantTests(
    'grant_concurrent_edit',
    (fixture) {
      test(
        'a stale budget edit cannot overwrite another tab’s confirmation edit',
        () async {
          final harness = fixture();
          final edit = await _interleaveEdits(harness);

          expect(await harness.storedGrant(edit.id), edit.afterFirstEdit);
          expect(
            (await harness.grantFor(edit.tabB, edit.id))['policy'],
            _confirmedPolicy,
          );
        },
      );

      test(
        'rereading after rejection lets the second tab keep both policy edits',
        () async {
          final harness = fixture();
          final edit = await _interleaveEdits(harness);
          final current = await harness.grantFor(edit.tabB, edit.id);
          final freshVersion = versionOf(current);
          expect(freshVersion, isNot(edit.staleVersion));
          expect(current['policy'], _confirmedPolicy);

          await harness.expectMutationSuccess(
            edit.tabB,
            updateGrant(
              edit.id,
              [readScope],
              version: freshVersion,
              confirmMode: AgentConfirmMode.allOutward,
              budget: 50,
            ),
            'agentGrantUpdate',
          );
          expect((await harness.grantFor(edit.tabB, edit.id))['policy'], {
            ..._confirmedPolicy,
            'dailyOutwardBudget': 50,
          });
        },
      );

      test(
        'a stale scopes-only edit cannot replace another tab’s scopes',
        () async {
          final harness = fixture();
          final id = await harness.seedGrant(scopes: [readScope, trustScope]);
          final tabA = await harness.humanJwt();
          final tabB = await harness.humanJwt();
          final version = await harness.grantVersion(tabB, id);
          expect(await harness.grantVersion(tabA, id), version);

          await harness.expectMutationSuccess(
            tabA,
            updateGrant(id, [readScope], version: version),
            'agentGrantUpdate',
          );
          final afterFirstEdit = await harness.storedGrant(id);
          // Further narrowing would be allowed if this tab had read the new version.
          await harness.expectMutationRefused(
            tabB,
            updateGrant(id, [], version: version),
          );
          expect(await harness.storedGrant(id), afterFirstEdit);
          final grant = await harness.grantFor(tabB, id);
          expect(grant['scopes'], [readScope]);
          expect(grant['policy'], _initialPolicy);
          await harness.expectMutationSuccess(
            tabB,
            updateGrant(id, [], version: versionOf(grant)),
            'agentGrantUpdate',
          );
          expect((await harness.grantFor(tabB, id))['scopes'], isEmpty);
        },
      );

      test(
        'exactly one simultaneous edit wins and its policy is persisted',
        () async {
          final harness = fixture();
          final id = await harness.seedGrant();
          final tabA = await harness.humanJwt();
          final tabB = await harness.humanJwt();
          final version = await harness.grantVersion(tabA, id);
          expect(await harness.grantVersion(tabB, id), version);

          final responses = await Future.wait([
            harness.graphqlBody(
              tabA,
              updateGrant(
                id,
                [readScope],
                version: version,
                confirmMode: AgentConfirmMode.allOutward,
              ),
            ),
            harness.graphqlBody(
              tabB,
              updateGrant(id, [readScope], version: version, budget: 50),
            ),
          ]);
          final winners = [
            for (final (index, body) in responses.indexed)
              if (body case {'data': {'agentGrantUpdate': true}}) index,
          ];
          expect(winners, hasLength(1), reason: '$responses');
          final winner = winners.single;
          expect(responses[winner]['errors'], isNull);
          expectMutationRefusedBody(responses[1 - winner]);
          final stored =
              jsonDecode(await harness.storedGrant(id)) as Map<String, Object?>;
          expect(stored['policy'], {
            'confirm_mode': winner == 0 ? 'all_outward' : 'negative_only',
            'admission_mode': 'any',
            'daily_outward_budget': winner == 0 ? 200 : 50,
          });
        },
      );

      test(
        'using the assistant advances last-used time without making the owner’s edit stale',
        () async {
          final harness = fixture();
          final tokens = await harness.issueGrant(scopes: [readScope]);
          final id = await harness.grantId(tokens);
          final jwt = await harness.humanJwt();
          final beforeUse = await harness.grantFor(jwt, id);
          final version = versionOf(beforeUse);

          expect(
            requireResult(
              await harness.probe.post(read.name, token: tokens.access),
            ),
            containsPair('performed', true),
          );
          final afterUse = await harness.grantFor(jwt, id);
          expect(afterUse['lastUsedAt'], isNotNull);
          expect(afterUse['lastUsedAt'], isNot(beforeUse['lastUsedAt']));
          expect(versionOf(afterUse), version);

          await harness.expectMutationSuccess(
            jwt,
            updateGrant(id, [readScope], version: version, budget: 50),
            'agentGrantUpdate',
          );
          expect((await harness.grantFor(jwt, id))['policy'], {
            ..._initialPolicy,
            'dailyOutwardBudget': 50,
          });
        },
      );
    },
    requestContext: read.requestContext,
    connections: 4,
  );
}

Future<({String id, String tabB, Object staleVersion, String afterFirstEdit})>
_interleaveEdits(McpPgFixture harness) async {
  final id = await harness.seedGrant();
  final tabA = await harness.humanJwt();
  final tabB = await harness.humanJwt();
  final beforeA = await harness.grantFor(tabA, id);
  final beforeB = await harness.grantFor(tabB, id);
  expect(beforeA['policy'], _initialPolicy);
  expect(beforeB['policy'], _initialPolicy);
  final version = versionOf(beforeB);
  expect(versionOf(beforeA), version);

  await harness.expectMutationSuccess(
    tabA,
    updateGrant(
      id,
      [readScope],
      version: version,
      confirmMode: AgentConfirmMode.allOutward,
    ),
    'agentGrantUpdate',
  );
  final afterFirstEdit = await harness.storedGrant(id);
  await harness.expectMutationRefused(
    tabB,
    updateGrant(id, [readScope], version: version, budget: 50),
  );
  return (
    id: id,
    tabB: tabB,
    staleVersion: version,
    afterFirstEdit: afterFirstEdit,
  );
}
