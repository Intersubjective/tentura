@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_human_only', (fixture) {
  for (final field in [
    'myAgentGrants',
    'agentGrantUpdate',
    'agentGrantRevoke',
  ]) {
    test('a valid OAuth agent bearer cannot call $field', () async {
      final harness = fixture();
      final tokens = await harness.issueGrant(scopes: [readScope, trustScope]);
      await harness.probe.ping(tokens.access);
      final id = await harness.grantId(tokens);
      final jwt = await harness.humanJwt();
      final document = switch (field) {
        'myAgentGrants' => listGrants,
        'agentGrantUpdate' => updateGrant(
          id,
          [readScope],
          version: await harness.grantVersion(jwt, id),
          budget: 50,
        ),
        _ => revokeGrant(id),
      };
      final before = await harness.storedGrant(id);

      final denied = await harness.graphql(tokens.access, document);
      final body = await denied.readAsString();
      expect(denied.statusCode, 401, reason: body);
      expect(await harness.storedGrant(id), before);

      // The JWT control uses the identical document, so a middleware 401
      // cannot give a green test when the requested operation is absent.
      final allowed = await harness.graphqlSuccess(jwt, document, field);
      if (field == 'myAgentGrants') {
        expect(allowed, [containsPair('id', id)]);
      } else {
        expect(allowed, isTrue);
      }
    });
  }
});
