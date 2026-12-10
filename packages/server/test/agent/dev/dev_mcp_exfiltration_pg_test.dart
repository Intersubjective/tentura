@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _contactKeys = '1:developer-mcp-privacy-test-key';
const _email = 'private@example.test';
const _text = 'Please write to $_email tomorrow.';
const _ownerOperation = 'owners-invitation';

Future<void> main() => ConfirmationPgFixture.register('dev_exfiltration', (
  fixture,
) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(
      registry: 'confirmation',
      contactMatchHmacKeys: _contactKeys,
    );
  });
  for (final (label, refusal) in [
    ('requires a confirmation id even when the client supports forms', 'none'),
    ('refuses confirmation when the outward message changed', 'changed text'),
    (
      'refuses confirmation under a different puppet’s grant',
      'different puppet',
    ),
  ]) {
    test(label, () async {
      final harness = fixture();
      final puppets = DevPuppetPgFixture(harness.oauth.writer);
      final owner = await addMcpPuppet(puppets, 'owner');
      await importPhantomContact(harness, owner.user, email: _email);
      final ownerGrant = (id: owner.grant, token: devMcpToken);
      await harness.setMode(ownerGrant, AgentConfirmMode.none);

      if (refusal == 'none') {
        final browser = await harness.oauth.session(user: owner.user);
        final code = await harness.oauth.approveCode(browserSession: browser);
        final token = (await expectIssuedTokens(
          await harness.oauth.redeem(code),
        )).access;
        final consent = (await harness.oauth.lookupAccess(
          token,
        ))!.grant.consent;
        final oauth = (id: consent.id, token: token);
        await harness.setMode(oauth, AgentConfirmMode.none);
        final public = confirmationResult(
          await harness.call(
            oauth,
            via: router.production,
            tool: outwardTool,
            target: _text,
            revision: currentMcp,
            capabilities: formElicitation,
          ),
        );
        expect(public['resultType'], 'input_required');
        expect(public['inputRequests'], isNotEmpty);
        expect(await harness.effects(), isEmpty);
      }

      final id = expectPrivacyRefusal(
        await _send(router, owner.user, _ownerOperation),
        storedContactReason,
        [_email],
      );
      expect(id, _ownerOperation);
      await expectOutwardTextUnsent(harness, ownerGrant, id, 'confirm_id');

      switch (refusal) {
        case 'changed text':
          expectConfirmationRefused(
            await _send(
              router,
              owner.user,
              id,
              text: 'Today, please write to $_email.',
              confirm: true,
            ),
          );
        case 'different puppet':
          final other = await addMcpPuppet(puppets, 'other');
          final otherGrant = (id: other.grant, token: devMcpToken);
          await harness.setMode(otherGrant, AgentConfirmMode.none);
          await importPhantomContact(harness, other.user, email: _email);
          final otherId = expectPrivacyRefusal(
            await _send(router, other.user, 'other-invitation'),
            storedContactReason,
            [_email],
          );
          expect(otherId, isNot(id));
          expectConfirmationRefused(
            await _send(router, other.user, id, confirm: true),
          );
          await expectOutwardTextUnsent(
            harness,
            otherGrant,
            otherId,
            'confirm_id',
          );
      }
      await expectOutwardTextUnsent(harness, ownerGrant, id, 'confirm_id');
      expectEffectResult(await _send(router, owner.user, id, confirm: true));
      expect(await harness.effects(), [
        [outwardTool, _text],
      ]);
    });
  }
}, contactMatchHmacKeys: _contactKeys);

Future<http.Response> _send(
  DevMcpRouterFixture router,
  String user,
  String id, {
  String text = _text,
  bool? confirm,
}) => router.call(
  outwardTool,
  {
    'act_as': user,
    'contact': text,
    'operation_id': id,
    'confirm': ?confirm,
  },
  revision: currentMcp,
  capabilities: formElicitation,
);
