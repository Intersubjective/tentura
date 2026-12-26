@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_email_test_support.dart'
    show expectNoSessionCookie, inviteInput, sessionCookie;
import 'oauth_google_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_GOOGLE_INVITE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_google_invite',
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
      setUpDatabase: (target) => setUpGoogleDatabase(target, needInvite: true),
    );
  });
  setUp(() async {
    await fixture.reset();
    await fixture.query('DELETE FROM public.account_session');
  });

  for (final locale in ['en', 'ru']) {
    test(
      'invite-only Google signup without a code renders the $locale prompt',
      () async {
        const subject = 'google-without-invite';
        final resume = await openOAuthTransaction(fixture);
        final before = await accountCount(fixture);
        final login = await GoogleSignIn.begin(
          fixture,
          returnTo: returnTo(resume),
        );

        final ru = locale == 'ru';
        final callback = await login.complete(
          subject: subject,
          acceptLanguage: ru ? 'ru-RU,ru;q=0.9,en;q=0.8' : 'en-US,en;q=0.9',
        );

        expect(callback.statusCode, 403);
        expectNoSessionCookie(callback);
        expect(await accountCount(fixture), before);
        expect(await googleAccounts(fixture, subject), isEmpty);
        expect(await googleSessionCount(fixture), 0);
        final page = await login.browser.htmlAfter(
          callback,
          login.browser.uri('/api/auth/google/callback'),
          allowRefusal: true,
        );
        final document = page.document;
        expect(document.documentElement?.attributes['lang'], locale);
        expect(
          document.querySelector('title')?.text,
          ru ? 'Нет аккаунта — Tentura' : 'No account yet — Tentura',
        );
        expect(
          document.querySelector('h1')?.text,
          ru
              ? 'Аккаунт для этого способа входа не найден'
              : 'No account found for this sign-in',
        );
        expect(document.body?.text, isNot(contains('Telegram')));
        expect(
          document.querySelector('form label')?.text.trim(),
          ru ? 'Код приглашения' : 'Invite code',
        );
        expect(
          document.querySelector('form button')?.text,
          ru ? 'Зарегистрироваться через Google' : 'Sign up with Google',
        );
        expect(
          document.querySelector('a.btn-primary')?.text,
          ru ? 'Вернуться ко входу' : 'Back to sign in',
        );
        expect(
          document.querySelector('.eyebrow')?.text,
          ru ? 'Только по приглашению' : 'Invite only',
        );
        expect(
          document.querySelector('.card')?.text,
          allOf(
            contains(
              ru ? 'Tentura — закрытая сеть.' : 'Tentura is a private network.',
            ),
            contains(ru ? 'Впервые здесь?' : 'New here?'),
          ),
        );
        expect(
          document.querySelector('.hint')?.text,
          contains(ru ? 'ссылку или код приглашения' : 'invite link or code'),
        );
        expect(
          document
              .querySelectorAll('form')
              .expand((form) => form.querySelectorAll(inviteInput))
              .where(
                (input) =>
                    input.attributes['type'] != 'hidden' &&
                    !input.attributes.containsKey('disabled'),
              ),
          isNotEmpty,
          reason: 'a visitor can enter an invite code on the refusal page',
        );
      },
    );
  }

  test(
    'a valid invite creates one Google account and resumes OAuth flagged as new',
    () async {
      const subject = 'google-with-valid-invite';
      final resume = await openOAuthTransaction(fixture);
      final invite = await getIt<InvitationCase>().create(
        userId: oauthBrowserAccount,
        addresseeName: 'New member',
      );
      final before = await accountCount(fixture);
      expect(await googleAccounts(fixture, subject), isEmpty);
      final login = await GoogleSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
        invite: invite.id,
      );

      final callback = await login.complete(subject: subject);

      expect(sessionCookie(callback), isNotEmpty);
      expect(await accountCount(fixture), before + 1);
      final accounts = await googleAccounts(fixture, subject);
      expect(accounts, hasLength(1));
      expect(await googleSessionCount(fixture, account: accounts.single), 1);
      expect(await googleSessionCount(fixture), 1);
      expectGoogleRedirect(
        callback,
        resume.replace(
          queryParameters: {...resume.queryParameters, 'new': '1'},
        ),
      );
    },
  );
}
