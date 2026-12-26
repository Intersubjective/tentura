// The workspace resolves the HTML parser through Flutter.
// ignore_for_file: depend_on_referenced_packages

@Tags(['pg'])
library;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart'
    show EmailBrowser, expectNoSessionCookie, sessionCookie;
import 'oauth_google_test_support.dart'
    show
        GoogleSignIn,
        accountCount,
        oauthBrowserAccount,
        openOAuthTransaction,
        returnTo,
        warmupDestination;
import 'oauth_telegram_test_support.dart';

const _telegramStart = '/api/auth/telegram/start';
const _googleStart = '/api/auth/google/start';

const _locales = [
  (lang: 'en', accept: 'en-US,en;q=0.9'),
  (lang: 'ru', accept: 'ru-RU,ru;q=0.9,en;q=0.8'),
];

const _signIn = {
  'en': 'Sign in with Telegram',
  'ru': 'Войти через Telegram',
};
const _signUp = {
  'en': 'Sign up with Telegram',
  'ru': 'Зарегистрироваться через Telegram',
};
const _googleSignUp = {
  'en': 'Sign up with Google',
  'ru': 'Зарегистрироваться через Google',
};
const _haveProfile = {
  'en':
      'Already have a profile? Sign in another way, then add Telegram in '
      'Settings.',
  'ru':
      'Уже есть профиль? Войдите другим способом и добавьте Telegram в '
      'настройках.',
};

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_AUTHORIZE_PAGE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_authorize_page',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;

  void useServer({
    bool needInvite = false,
    bool google = false,
    bool telegram = true,
    bool preload = false,
  }) {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) => setUpTelegramDatabase(
          target,
          needInvite: needInvite,
          google: google,
          telegram: telegram,
          preload: preload,
        ),
      );
    });
    setUp(() async {
      await fixture.reset();
      await fixture.query('DELETE FROM public.account_session');
    });
  }

  /// The sign-in page of the transaction [resume], with its browser.
  Future<({EmailBrowser browser, Document page, Response response})> signInPage(
    Uri resume, {
    String? accept,
  }) async {
    final browser = EmailBrowser(fixture);
    final response = await browser.send(resume, acceptLanguage: accept);
    return (
      browser: browser,
      page: await expectOAuthHtml(response),
      response: response,
    );
  }

  List<Element> linksTo(Document page, String path) => [
    for (final link in page.querySelectorAll('a[href]'))
      if (Uri.parse(link.attributes['href']!).path == path) link,
  ];

  Uri linkUri(EmailBrowser browser, Document page) {
    final links = linksTo(page, _telegramStart);
    expect(links, hasLength(1), reason: 'one Telegram sign-in link');
    return browser.uri(links.single.attributes['href']!);
  }

  void expectReturnsTo(Uri start, Uri resume) => expect(
    resume.resolve(start.queryParameters['returnTo'] ?? ''),
    resume,
    reason: 'sign-in returns to the same transaction',
  );

  List<Element> formsTo(Document page, String path) => [
    for (final form in page.querySelectorAll('form'))
      if (form.attributes['action'] == path) form,
  ];

  /// Checks the invite form at [action] and returns the address its submit
  /// sends the browser to with [invite] typed in.
  Uri inviteSubmission(
    Document page,
    Uri resume, {
    required String action,
    required String button,
    String invite = 'Iinvite',
  }) {
    final forms = formsTo(page, action);
    expect(forms, hasLength(1), reason: 'one invite form to $action');
    final form = forms.single;
    expect(form.attributes['method']?.toLowerCase() ?? 'get', 'get');
    final hidden = form.querySelector('input[name="returnTo"]');
    expect(hidden?.attributes['type'], 'hidden');
    expect(
      resume.resolve(hidden?.attributes['value'] ?? ''),
      resume,
      reason: 'the invite form returns to the same transaction',
    );
    final input = form.querySelector('input[name="invite"]');
    expect(input, isNotNull, reason: 'a field for the invite code');
    expect(input!.attributes['type'], isNot('hidden'));
    expect(input.attributes, contains('required'));
    expect(input.attributes, isNot(contains('disabled')));
    expect(pageText(form.querySelector('button')?.text), button);
    return resume
        .resolve(action)
        .replace(
          queryParameters: {
            'returnTo': hidden!.attributes['value'],
            'invite': invite,
          },
        );
  }

  Future<String> createInvite() async => (await getIt<InvitationCase>().create(
    userId: oauthBrowserAccount,
    addresseeName: 'New member',
  )).id;

  /// The 403 page shown for the callback answer [callback].
  Future<Document> refusal(Response callback) async {
    final body = await callback.readAsString();
    expect(callback.statusCode, 403, reason: body);
    expect(callback.mimeType, 'text/html');
    expectNoSessionCookie(callback);
    return html.parse(body);
  }

  String visibleText(Document page) => pageText(
    '${page.querySelector('title')?.text} ${page.body?.text}',
  );

  group('An authorization page with Google and Telegram, invites required', () {
    useServer(needInvite: true, google: true);

    for (final locale in _locales) {
      test(
        'offers Telegram after Google for the same transaction, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final sign = await signInPage(resume, accept: locale.accept);

          final telegram = linksTo(sign.page, _telegramStart);
          final google = linksTo(sign.page, _googleStart);
          expect(telegram, hasLength(1));
          expect(google, hasLength(1));
          expect(pageText(telegram.single.text), _signIn[locale.lang]);
          final links = sign.page.querySelectorAll('a');
          expect(
            links.indexOf(telegram.single),
            greaterThan(links.indexOf(google.single)),
            reason: 'Telegram comes under Google',
          );
          expectReturnsTo(linkUri(sign.browser, sign.page), resume);
        },
      );

      test(
        'has a Telegram invite form for the same transaction, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final sign = await signInPage(resume, accept: locale.accept);

          inviteSubmission(
            sign.page,
            resume,
            action: _telegramStart,
            button: _signUp[locale.lang]!,
          );
        },
      );

      test(
        'a new person refused after Telegram is offered Telegram again, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final before = await accountCount(fixture);
          final login = await TelegramSignIn.begin(
            fixture,
            returnTo: returnTo(resume),
          );

          final page = await refusal(
            await login.complete(
              telegramPerson('tg-uninvited'),
              acceptLanguage: locale.accept,
            ),
          );

          expect(await accountCount(fixture), before);
          inviteSubmission(
            page,
            resume,
            action: _telegramStart,
            button: _signUp[locale.lang]!,
          );
          expect(formsTo(page, _googleStart), isEmpty);
          expect(visibleText(page), isNot(contains('Google')));
          expect(visibleText(page), contains(_haveProfile[locale.lang]));
          expect(
            visibleText(page),
            allOf(
              contains(
                locale.lang == 'ru'
                    ? 'Tentura — закрытая сеть.'
                    : 'Tentura is a private network.',
              ),
              contains(locale.lang == 'ru' ? 'Впервые здесь?' : 'New here?'),
            ),
          );
        },
      );

      test(
        'a new person refused after Google is offered Google only, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final login = await GoogleSignIn.begin(
            fixture,
            returnTo: returnTo(resume),
          );

          final page = await refusal(
            await login.complete(
              subject: 'google-uninvited',
              acceptLanguage: locale.accept,
            ),
          );

          inviteSubmission(
            page,
            resume,
            action: _googleStart,
            button: _googleSignUp[locale.lang]!,
          );
          expect(formsTo(page, _telegramStart), isEmpty);
          expect(visibleText(page), isNot(contains('Telegram')));
        },
      );

      test(
        'a person refused after an ordinary Telegram sign-in is told how to '
        'add Telegram to a profile, without an invite form, in ${locale.lang}',
        () async {
          final login = await TelegramSignIn.begin(fixture);

          final page = await refusal(
            await login.complete(
              telegramPerson('tg-uninvited-ordinary'),
              acceptLanguage: locale.accept,
            ),
          );

          expect(visibleText(page), contains(_haveProfile[locale.lang]));
          expect(page.querySelectorAll('form'), isEmpty);
        },
      );
    }

    test(
      'a new member joins with an invite code through the confirmation step, '
      'then sets up a profile for the same transaction',
      () async {
        const subject = 'tg-invited-from-assistant';
        final invite = await createInvite();
        final resume = await openOAuthTransaction(fixture);
        final sign = await signInPage(resume);
        final before = await accountCount(fixture);
        final submit = inviteSubmission(
          sign.page,
          resume,
          action: _telegramStart,
          button: _signUp['en']!,
          invite: invite,
        );
        final login = TelegramSignIn(
          sign.browser,
          await sign.browser.send(submit),
        );

        final confirmation = await TelegramConfirmation.read(
          login.browser,
          await login.complete(telegramPerson(subject)),
        );
        expect(await accountCount(fixture), before);
        final callback = await confirmation.createProfile();

        expect(callback.statusCode, anyOf(302, 303));
        expect(sessionCookie(callback), isNotEmpty);
        expect(
          resume.resolve(callback.headers['location']!),
          resume.replace(
            queryParameters: {...resume.queryParameters, 'new': '1'},
          ),
        );
        expect(await accountCount(fixture), before + 1);
        final account = (await telegramCredentials(
          fixture,
          subject,
        )).single.last;
        final claimant = await fixture.query(
          'SELECT invited_id FROM public.invitation WHERE id = @id',
          {'id': invite},
        );
        expect(claimant.single.single, account);
        expectProfileSetupForm(
          await expectOAuthHtml(await login.browser.send(resume)),
          resume,
        );
      },
    );
  });

  group('An authorization page with only Telegram, invites not required', () {
    useServer();
    setUpAll(
      () => addTelegramCredential(
        fixture,
        id: 'CreturningTelegram',
        account: oauthBrowserAccount,
        subject: 'returning-telegram',
      ),
    );

    for (final locale in _locales) {
      test(
        'has the Telegram link, no Google and no invite form, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final sign = await signInPage(resume, accept: locale.accept);

          expectReturnsTo(linkUri(sign.browser, sign.page), resume);
          expect(
            pageText(linksTo(sign.page, _telegramStart).single.text),
            _signIn[locale.lang],
          );
          expect(sign.page.outerHtml.toLowerCase(), isNot(contains('google')));
          expect(formsTo(sign.page, _telegramStart), isEmpty);
        },
      );
    }

    test(
      'takes an existing Telegram member through Telegram back to consent for '
      'the same transaction',
      () async {
        final resume = await openOAuthTransaction(fixture);
        final sign = await signInPage(resume);
        final before = await accountCount(fixture);
        final login = TelegramSignIn(
          sign.browser,
          await sign.browser.send(linkUri(sign.browser, sign.page)),
        );

        final callback = await login.complete(
          telegramPerson('returning-telegram'),
        );

        expect(callback.statusCode, anyOf(302, 303));
        expect(sessionCookie(callback), isNotEmpty);
        expect(resume.resolve(callback.headers['location']!), resume);
        expect(await accountCount(fixture), before);
        expectConsentDecision(
          await expectOAuthHtml(await login.browser.send(resume)),
          resume,
          resume.queryParameters['tx']!,
        );
      },
    );
  });

  group('An authorization page with Google and Telegram, invites not '
      'required', () {
    useServer(google: true);

    for (final locale in _locales) {
      test(
        'offers Telegram after Google and has no invite form, '
        'in ${locale.lang}',
        () async {
          final resume = await openOAuthTransaction(fixture);
          final sign = await signInPage(resume, accept: locale.accept);

          final google = linksTo(sign.page, _googleStart);
          expect(google, hasLength(1));
          expectReturnsTo(linkUri(sign.browser, sign.page), resume);
          final telegram = linksTo(sign.page, _telegramStart).single;
          expect(pageText(telegram.text), _signIn[locale.lang]);
          final links = sign.page.querySelectorAll('a');
          expect(
            links.indexOf(telegram),
            greaterThan(links.indexOf(google.single)),
            reason: 'Telegram comes under Google',
          );
          expect(formsTo(sign.page, _telegramStart), isEmpty);
          expect(formsTo(sign.page, _googleStart), isEmpty);
        },
      );
    }
  });

  group('Starting Telegram from an authorization page on a server that warms '
      'up the app before OAuth', () {
    useServer(needInvite: true, preload: true);

    test(
      'is not blocked by the page policy and goes straight to Telegram from '
      'the link and from the invite form',
      () async {
        // An app sign-in on this server does get the warm-up page, so the
        // direct redirects below are not just preload being off.
        final appStart = (await TelegramSignIn.begin(
          fixture,
          returnTo: '/invite/abc',
        )).start;
        expect(
          warmupDestination(appStart, await appStart.readAsString()).host,
          'oauth.telegram.org',
        );
        final invite = await createInvite();
        final resume = await openOAuthTransaction(fixture);
        final sign = await signInPage(resume);

        final formAction =
            (sign.response.headers['content-security-policy'] ?? '')
                .split(';')
                .map(pageText)
                .where(
                  (directive) => directive.split(' ').first == 'form-action',
                );
        for (final directive in formAction) {
          final sources = directive.split(' ').skip(1);
          expect(sources, contains("'self'"));
          expect(
            sources,
            anyOf(
              contains('https://oauth.telegram.org'),
              contains('https:'),
            ),
          );
        }
        final submit = inviteSubmission(
          sign.page,
          resume,
          action: _telegramStart,
          button: _signUp['en']!,
          invite: invite,
        );
        expectTelegramAuthorize(
          await sign.browser.fork().send(linkUri(sign.browser, sign.page)),
        );
        expectTelegramAuthorize(await sign.browser.fork().send(submit));
      },
    );
  });

  for (final needInvite in [true, false]) {
    group('An authorization page without Telegram configured, invites '
        '${needInvite ? '' : 'not '}required', () {
      useServer(needInvite: needInvite, google: true, telegram: false);

      for (final locale in _locales) {
        test('never mentions Telegram, in ${locale.lang}', () async {
          final resume = await openOAuthTransaction(fixture);
          final sign = await signInPage(resume, accept: locale.accept);

          expect(linksTo(sign.page, _googleStart), hasLength(1));
          expect(
            sign.page.outerHtml.toLowerCase(),
            isNot(contains('telegram')),
          );
        });
      }
    });
  }
}
