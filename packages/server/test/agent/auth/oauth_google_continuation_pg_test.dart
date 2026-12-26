@Tags(['pg'])
library;

import 'dart:io' show Cookie;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/http/auth_invite_required_page.dart';
import 'package:tentura_server/api/http/oauth_state_codec.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart' show sessionCookie;
import 'oauth_google_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_GOOGLE_CONTINUATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_google_continue',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(
      target,
      setUpDatabase: setUpGoogleDatabase,
    );
    await fixture.query(
      'INSERT INTO public.account_credential (id, account_id, type, identifier) '
      "VALUES ('CreturningGoogle', @account, @type, 'returning-google')",
      {'account': oauthBrowserAccount, 'type': CredentialType.oidcGoogle.wire},
    );
  });
  setUp(() => fixture.reset());

  test(
    'OAuth starts at Google directly while invite sign-in warms the app',
    () async {
      final invite = await GoogleSignIn.begin(fixture, returnTo: '/invite/abc');
      expect(
        warmupDestination(invite.start, invite.startBody),
        invite.providerUri,
      );
      final inviteCallback = await invite.complete(subject: 'returning-google');
      expect(sessionCookie(inviteCallback), isNotEmpty);
      final inviteDestination = warmupDestination(
        inviteCallback,
        await inviteCallback.readAsString(),
      );
      expect(inviteDestination.origin, fixture.origin);
      expect(inviteDestination.path, '/invite/abc');

      final resume = await openOAuthTransaction(fixture);
      final oauth = await GoogleSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
      );
      expect(
        oauth.start.statusCode,
        302,
        reason: 'OAuth login skips app warm-up',
      );
      expect(oauth.providerUri.host, 'accounts.google.com');
    },
  );

  test(
    'a new Google account is redirected to OAuth profile setup',
    () async {
      const subject = 'new-google';
      const providerName = 'Alex from Google';
      final resume = await openOAuthTransaction(fixture);
      final login = await GoogleSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
      );
      expect(await googleAccounts(fixture, subject), isEmpty);

      final callback = await login.complete(
        subject: subject,
        name: providerName,
      );

      expect(sessionCookie(callback), isNotEmpty);
      final accounts = await googleAccounts(fixture, subject);
      expect(accounts, hasLength(1));
      final profile = await fixture.query(
        'SELECT display_name FROM public."user" WHERE id = @account',
        {'account': accounts.single},
      );
      expect(profile.single.single, providerName);
      final destination = expectGoogleRedirect(
        callback,
        resume.replace(
          queryParameters: {...resume.queryParameters, 'new': '1'},
        ),
      );
      final setup = await expectOAuthHtml(
        await login.browser.send(destination),
      );
      expectProfileSetupForm(setup, destination);
    },
  );

  test(
    'an existing Google account returns directly to consent without a flag',
    () async {
      const subject = 'returning-google';
      final resume = await openOAuthTransaction(fixture);
      final login = await GoogleSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
      );
      expect(await googleAccounts(fixture, subject), [oauthBrowserAccount]);

      final callback = await login.complete(subject: subject);

      expect(sessionCookie(callback), isNotEmpty);
      final destination = expectGoogleRedirect(callback, resume);
      final consent = await expectOAuthHtml(
        await login.browser.send(destination),
      );
      expectConsentDecision(
        consent,
        destination,
        resume.queryParameters['tx']!,
      );
    },
  );

  group('the Google callback given a signed state cookie', () {
    const state = 'state123';

    String stateFor(OidcProviderId provider) =>
        OAuthStateCodec(getIt<Env>()).encode(
          OAuthStatePayload(
            provider: provider,
            state: state,
            codeVerifier: 'verifier',
            nonce: 'nonce456',
            returnTo: '${fixture.origin}/',
          ),
        );

    String stateWithoutProvider() =>
        JWT({
          'state': state,
          'cv': 'verifier',
          'nonce': 'nonce456',
          'returnTo': '${fixture.origin}/',
        }).sign(
          getIt<Env>().privateKey,
          algorithm: JWTAlgorithm.EdDSA,
          expiresIn: const Duration(minutes: 5),
        );

    /// Opens the callback with a matching state and a code, and records every
    /// request the server makes to a provider.
    Future<({Response response, List<Uri> providerCalls})> openCallback(
      String stateCookie,
    ) async {
      final providerCalls = <Uri>[];
      final response = await http.runWithClient(
        () async => await fixture.api(
          Request(
            'GET',
            Uri.parse(fixture.origin).replace(
              path: '/api/auth/google/callback',
              queryParameters: {'code': 'fake-provider-code', 'state': state},
            ),
            headers: {'cookie': '$kCookieOAuthStateName=$stateCookie'},
          ),
        ),
        () => MockClient((request) async {
          providerCalls.add(request.url);
          return http.Response('{"error":"invalid_grant"}', 400);
        }),
      );
      return (response: response, providerCalls: providerCalls);
    }

    for (final (name, stateCookie) in [
      ('issued for Telegram', () => stateFor(OidcProviderId.telegram)),
      ('issued without a provider', stateWithoutProvider),
    ]) {
      test('refuses one $name before contacting a provider', () async {
        final sessionsBefore = await googleSessionCount(fixture);

        final (:response, :providerCalls) = await openCallback(stateCookie());

        expect(response.statusCode, 302);
        expect(
          response.headers['location'],
          '${publicLandingUrl(fixture.origin)}?auth_error=google_failed',
        );
        final stateCookies = (response.headersAll['set-cookie'] ?? <String>[])
            .map(Cookie.fromSetCookieValue)
            .where((cookie) => cookie.name == kCookieOAuthStateName);
        expect(stateCookies, hasLength(1));
        expect(stateCookies.single.value, isEmpty);
        expect(stateCookies.single.maxAge, 0);
        expect(sessionCookie(response), isNull);
        expect(await googleSessionCount(fixture), sessionsBefore);
        expect(providerCalls, isEmpty);
      });
    }

    test('exchanges the code when it was issued for Google', () async {
      final (response: _, :providerCalls) = await openCallback(
        stateFor(OidcProviderId.google),
      );
      expect(providerCalls, [Uri.https('oauth2.googleapis.com', '/token')]);
    });
  });
}
