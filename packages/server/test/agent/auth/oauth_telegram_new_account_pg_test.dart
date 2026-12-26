@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart' show sessionCookie;
import 'oauth_google_test_support.dart' show openOAuthTransaction, returnTo;
import 'oauth_telegram_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_NEW_ACCOUNT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_new_account',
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
      setUpDatabase: setUpTelegramDatabase,
    );
  });

  test(
    'a new Telegram account authorizing an assistant must set up its profile '
    'first, even without the new-account flag',
    () async {
      const subject = 'tg-new-oauth';
      final resume = await openOAuthTransaction(fixture);
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
      );

      final confirmation = await TelegramConfirmation.read(
        login.browser,
        await login.complete(telegramPerson(subject)),
      );
      Future<Object?> pendingSetup() async => (await fixture.query(
        'SELECT profile_setup_user_id FROM public.oauth_authorize_tx '
        'WHERE id::text = @tx',
        {'tx': resume.queryParameters['tx']},
      )).single.single;
      expect(await pendingSetup(), isNull);
      expect(await telegramCredentials(fixture, subject), isEmpty);

      final callback = await confirmation.createProfile();

      expect(callback.statusCode, anyOf(302, 303));
      expect(sessionCookie(callback), isNotEmpty);
      expect(
        resume.resolve(callback.headers['location']!),
        resume.replace(
          queryParameters: {...resume.queryParameters, 'new': '1'},
        ),
      );
      final account = (await telegramCredentials(fixture, subject)).single.last;
      expect(await pendingSetup(), account);
      final profile = await fixture.query(
        'SELECT display_name FROM public."user" WHERE id = @account',
        {'account': account},
      );
      expect(profile.single.single, telegramName);

      final page = await expectOAuthHtml(await login.browser.send(resume));
      expectProfileSetupForm(page, resume);
    },
  );
}
