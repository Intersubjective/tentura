@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../token/oauth_token_pg_fixture.dart';
import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_revoke', (fixture) {
  for (final familyCount in [1, 2]) {
    final description = familyCount == 1
        ? 'revoking a grant rejects its access and refresh tokens'
        : 'revoking a grant revokes every family and rejects all its tokens';

    test(description, () async {
      final harness = fixture();
      final oauth = harness.oauth;
      final code = await harness.approveGrant(scopes: [readScope]);
      final issued = await expectIssuedTokens(await oauth.redeem(code));
      final id = await harness.grantId(issued);
      final tokens = [
        issued,
        if (familyCount == 2) await oauth.seedFamilyForCode(code),
      ];
      for (final pair in tokens) {
        final active = await oauth.lookupAccess(pair.access);
        expect(active?.grant.consent.id, id);
        await harness.probe.ping(pair.access);
      }
      final jwt = await harness.humanJwt();

      await harness.expectMutationSuccess(
        jwt,
        revokeGrant(id),
        'agentGrantRevoke',
      );

      for (final pair in tokens) {
        await harness.probe.expectUnauthorized(
          await harness.probe.post('ping', token: pair.access),
        );
      }
      final families = await oauth.query(
        'SELECT revoked_at FROM public.agent_token_family WHERE grant_id = @id::uuid',
        {'id': id},
      );
      expect(families, hasLength(familyCount));
      expect(families.map((row) => row.single), everyElement(isA<DateTime>()));
      for (final pair in tokens) {
        await expectOAuthError(
          await harness.refresh(pair.refresh),
          'invalid_grant',
        );
      }

      // An unrelated live grant must still be able to exchange a refresh token.
      await oauth.query('DELETE FROM public.oauth_authorize_tx');
      final live = await harness.issueGrant(scopes: [readScope]);
      final rotated = await expectIssuedTokens(
        await harness.refresh(live.refresh),
      );
      await harness.probe.ping(rotated.access);
    });
  }

  test(
    'lists the revoked grant and its revocation time alongside a live grant',
    () async {
      final harness = fixture();
      final revokedId = await harness.seedGrant();
      final liveId = await harness.seedGrant();
      final jwt = await harness.humanJwt();

      final before = await harness.databaseTime();
      await harness.expectMutationSuccess(
        jwt,
        revokeGrant(revokedId),
        'agentGrantRevoke',
      );
      final after = await harness.databaseTime();

      final grants = await harness.grants(jwt);
      expect(
        grants.map((grant) => grant['id']),
        unorderedEquals([revokedId, liveId]),
      );
      final revoked = grants.singleWhere((grant) => grant['id'] == revokedId);
      expect(revoked['revoked'], isTrue);
      final revokedAt = grantTimestamp(revoked['revokedAt']);
      expect(revokedAt.isBefore(before), isFalse);
      expect(revokedAt.isAfter(after), isFalse);

      final live = grants.singleWhere((grant) => grant['id'] == liveId);
      expect(live['revoked'], isFalse);
      expect(live['revokedAt'], isNull);
    },
  );
});
