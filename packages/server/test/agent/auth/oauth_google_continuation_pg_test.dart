@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';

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
}
