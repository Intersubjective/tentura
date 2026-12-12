@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'dev_login_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('login_routes', (fixture) {
  late DevMcpRouterFixture enabled;
  setUpAll(() async {
    enabled = await DevMcpRouterFixture.start();
    expectDevMcpInitialized(await enabled.initialize());
  });

  for (final (label, flag, environment, bearer) in [
    ('the enable flag is unset', null, 'dev', devMcpToken),
    ('the environment is production', 'true', 'prod', devMcpToken),
    (
      'the bearer is 31 characters',
      'true',
      'dev',
      devMcpToken.substring(0, 31),
    ),
    ('the bearer is unset', 'true', 'dev', null),
  ]) {
    test('redemption and developer MCP are both hidden when $label', () async {
      final db = fixture();
      final puppet = await addMcpPuppet(
        db,
        'gated-$environment-${flag ?? 'unset'}-${bearer?.length ?? 0}',
      );
      final link = await seedDevLogin(db, puppet.user);
      final before = await sessionAccounts(db);
      final disabled = await DevMcpRouterFixture.start(
        enabled: flag,
        environment: environment,
        token: bearer,
      );
      expect((await disabled.initialize(token: bearer)).statusCode, 404);
      final hidden = await redeemDevLogin(disabled, link);
      expect(hidden.statusCode, 404);
      expect(hidden.headers['set-cookie'], isNull);
      expect(await sessionAccounts(db), before);

      // A server that never registers the login route must not pass the gate
      // test. The very same link is still redeemable in the enabled router.
      expectLoginRedirect(await redeemDevLogin(enabled, link));
      final after = await sessionAccounts(db);
      expect(after.length, before.length + 1);
      expect(after.values.where((user) => user == puppet.user), hasLength(1));
    });
  }
});
