@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_ownership', (fixture) {
  test('each signed-in user lists only their own grants', () async {
    final harness = fixture();
    final otherUser = await harness.createUser();
    final ownId = await harness.seedGrant();
    final otherId = await harness.seedGrant(user: otherUser);
    final ownerJwt = await harness.humanJwt();
    final otherJwt = await harness.humanJwt(user: otherUser);

    expect((await harness.grants(ownerJwt)).map((row) => row['id']), [ownId]);
    expect((await harness.grants(otherJwt)).map((row) => row['id']), [otherId]);
  });

  test('only the grant owner can narrow or revoke it', () async {
    final harness = fixture();
    final otherUser = await harness.createUser();
    final id = await harness.seedGrant(
      user: otherUser,
      scopes: [readScope, trustScope],
    );
    final nonOwner = await harness.humanJwt();
    final owner = await harness.humanJwt(user: otherUser);
    final before = await harness.storedGrant(id);
    final update = updateGrant(
      id,
      [readScope],
      version: await harness.grantVersion(owner, id),
      budget: 50,
    );
    final revoke = revokeGrant(id);

    await harness.expectMutationRefused(nonOwner, update);
    expect(await harness.storedGrant(id), before);
    await harness.expectMutationRefused(nonOwner, revoke);
    expect(await harness.storedGrant(id), before);

    await harness.expectMutationSuccess(owner, update, 'agentGrantUpdate');
    await harness.expectMutationSuccess(owner, revoke, 'agentGrantRevoke');
  });
});
