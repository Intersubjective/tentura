@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('dev_confirmation', (
  fixture,
) {
  test(
    'a puppet with confirmation off executes a clean outward tool on the first call',
    () async {
      final harness = fixture();
      final puppets = DevPuppetPgFixture(harness.oauth.writer);
      final puppet = await addMcpPuppet(puppets, 'clean-outward');
      final browser = await harness.oauth.session(user: puppet.user);
      final code = await harness.oauth.approveCode(browserSession: browser);
      final token = (await expectIssuedTokens(
        await harness.oauth.redeem(code),
      )).access;
      final lookup = (await harness.oauth.lookupAccess(token))!;
      final oauth = (id: lookup.grant.consent.id, token: token);
      await harness.setMode(oauth, AgentConfirmMode.allOutward);
      final router = await DevMcpRouterFixture.start(registry: 'confirmation');
      const text = 'Please join the meeting tomorrow.';
      const id = 'send-invitation';

      expect(
        expectConfirmationRequired(
          await harness.call(
            oauth,
            via: router.production,
            tool: outwardTool,
            id: id,
            target: text,
          ),
        ),
        id,
      );
      expect(await harness.effects(), isEmpty);

      expectEffectResult(
        await router.call(outwardTool, {
          'act_as': puppet.user,
          'contact': text,
          'operation_id': id,
        }),
      );
      expect(await harness.effects(), [
        [outwardTool, text],
      ]);
    },
  );
});
