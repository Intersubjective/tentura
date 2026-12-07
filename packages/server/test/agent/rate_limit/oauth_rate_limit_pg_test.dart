@Tags(['pg'])
library;

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/shelf_test_peer.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'oauth_rate_limit_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_RATE_LIMIT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_rate_limit',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async => fixture = await startTokenFixture(target));
  setUp(() => fixture.reset());

  Future<void> useRegistrationAllowance() async {
    for (var i = 0; i < 10; i++) {
      await expectOAuthJson(await registerClient(fixture.api), 201);
    }
  }

  test('the eleventh registration from one IP gets a retry interval', () async {
    await useRegistrationAllowance();
    await expectRateLimited(await registerClient(fixture.api));
  });

  test(
    'varying forwarded addresses cannot extend a direct peer registration allowance',
    () async {
      for (var i = 1; i <= 10; i++) {
        await expectOAuthJson(
          await registerClient(fixture.api, forwardedFor: '198.51.100.$i'),
          201,
        );
      }
      await expectRateLimited(
        await registerClient(fixture.api, forwardedFor: '198.51.100.11'),
      );
    },
  );

  test(
    'one IP exhausting registrations leaves another IP free to register',
    () async {
      await useRegistrationAllowance();
      final exhausted = await registerClient(fixture.api);
      await expectOAuthJson(
        await registerClient(fixture.api, peer: '192.0.2.6'),
        201,
      );
      await expectRateLimited(exhausted);
    },
  );

  test('registrations resume when the IP registration window expires', () async {
    await useRegistrationAllowance();
    await expectRateLimited(await registerClient(fixture.api));

    final expired = await fixture.query(
      "UPDATE public.oauth_rate_limit SET window_start = window_start - INTERVAL '61 minutes' "
      'WHERE subject_key = @peer RETURNING count',
      {'peer': rateLimitPeer},
    );
    expect(expired, [
      [10],
    ]);
    await expectOAuthJson(await registerClient(fixture.api), 201);
  });

  test(
    'the thirty-first authorization from one IP gets a retry interval',
    () async {
      for (var i = 0; i < 30; i++) {
        await expectAuthorizeAccepted(await authorizeFromPeer(fixture));
      }
      await expectRateLimited(await authorizeFromPeer(fixture));
    },
  );

  test(
    'the sixty-first token request from one IP gets a retry interval',
    () async {
      Future<Response> exchangeUnknownCode() async => fixture.api(
        Request(
          'POST',
          agentClientTestOrigin.resolve('/oauth/token'),
          headers: const {'content-type': 'application/x-www-form-urlencoded'},
          context: shelfTestPeer(rateLimitPeer),
          body: Uri(
            queryParameters: {
              'grant_type': 'authorization_code',
              'code': newTokenFixtureValue(),
              'client_id': fixture.clientId,
              'redirect_uri': authorizeRedirect,
              'code_verifier':
                  'a-public-client-test-verifier-with-43-characters',
              'resource': fixture.resource,
            },
          ).query,
        ),
      );

      for (var i = 0; i < 60; i++) {
        await expectOAuthError(await exchangeUnknownCode(), 'invalid_grant');
      }
      await expectRateLimited(await exchangeUnknownCode());
    },
  );
}
