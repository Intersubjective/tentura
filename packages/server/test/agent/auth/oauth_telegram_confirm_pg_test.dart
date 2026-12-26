// The workspace resolves the HTML parser through Flutter.
// ignore_for_file: depend_on_referenced_packages

@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io' show File;

import 'package:clock/clock.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/pg_test_public_keys.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart'
    show EmailBrowser, expectNoSessionCookie, sessionCookie;
import 'oauth_google_test_support.dart'
    show
        GoogleSignIn,
        accountCount,
        googleAccounts,
        oauthBrowserAccount,
        openOAuthTransaction,
        returnTo;
import 'oauth_telegram_test_support.dart';

// Bearer tokens are accepted only for ids in the production format.
const _member = 'Uc3c3c3c3c3c3';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_CONFIRM_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_confirm',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;

  Future<void> resetSignIns() async {
    await fixture.reset();
    await fixture.query('DELETE FROM public.account_session');
  }

  Future<String> createInvite() async => (await getIt<InvitationCase>().create(
    userId: oauthBrowserAccount,
    addresseeName: 'New member',
  )).id;

  Future<Object?> claimantOf(String invite) async => (await fixture.query(
    'SELECT invited_id FROM public.invitation WHERE id = @id',
    {'id': invite},
  )).single.single;

  Future<TelegramConfirmation> openInvited(
    String invite,
    FakeTelegramOidc telegram, {
    String? acceptLanguage,
  }) => TelegramConfirmation.open(
    fixture,
    telegram,
    returnTo: '/invite/$invite',
    invite: invite,
    acceptLanguage: acceptLanguage,
  );

  void expectRedirect(Response response) =>
      expect(response.statusCode, anyOf(302, 303));

  Uri location(Response response) => Uri.parse(
    fixture.origin,
  ).resolve(response.headers['location']!);

  void expectSentToLandingAsFailed(Response response) {
    expectRedirect(response);
    expect(
      location(response).toString(),
      '${fixture.origin}/?auth_error=telegram_failed',
    );
    expectNoSessionCookie(response);
  }

  void expectConfirmationCleared(Response response, String name) {
    final cleared = [
      for (final header in response.headersAll['set-cookie'] ?? <String>[])
        if (header.startsWith('$name=')) header,
    ];
    expect(cleared, hasLength(1), reason: 'Set-Cookie for $name');
    expect(cleared.single, startsWith('$name=;'));
    expect(cleared.single.toLowerCase(), contains('max-age=0'));
  }

  group('When invites are required, an unknown Telegram person with an '
      'invite', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) =>
            setUpTelegramDatabase(target, needInvite: true, google: true),
      );
      await fixture.query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @id, @key)',
        {'id': _member, 'key': pgTestPublicKey('telegramconfirm', 1)},
      );
    });
    setUp(resetSignIns);

    test('is asked first: no account, session or used invite yet', () async {
      final invite = await createInvite();
      final before = await signUpRows(fixture);

      final page = await openInvited(invite, telegramPerson('tg-asked'));

      expectNoSessionCookie(page.response);
      page
        ..control(createProfileLabel)
        ..control(haveProfileLabel);
      expect(await signUpRows(fixture), before);
      expect(await claimantOf(invite), isNull);
    });

    for (final (:language, :header, :title, :create, :have, :hint) in [
      (
        language: 'en',
        header: 'en-US,en;q=0.9',
        title: 'No Tentura profile uses this Telegram yet',
        create: createProfileLabel.en,
        have: haveProfileLabel.en,
        hint: (String screen) =>
            'Already have a profile? Sign in another way, then add Telegram '
            'in Settings → $screen.',
      ),
      (
        language: 'ru',
        header: 'ru-RU,ru;q=0.9,en;q=0.8',
        title: 'К этому Telegram пока не привязан профиль Tentura',
        create: createProfileLabel.ru,
        have: haveProfileLabel.ru,
        hint: (String screen) =>
            'Уже есть профиль? Войдите другим способом и добавьте Telegram '
            'в настройках: „$screen“.',
      ),
    ]) {
      test('reads the page in $language, with the real name of the Settings '
          'screen', () async {
        final strings =
            jsonDecode(
                  File('../client/l10n/app_$language.arb').readAsStringSync(),
                )
                as Map<String, Object?>;

        final page = await openInvited(
          await createInvite(),
          telegramPerson('tg-copy-$language'),
          acceptLanguage: header,
        );

        final document = page.document;
        expect(document.documentElement?.attributes['lang'], language);
        expect(pageText(document.querySelector('h1')?.text), title);
        final createControl = page.control(createProfileLabel);
        expect(pageText(createControl.text), create);
        expect(createControl.classes, contains('btn-primary'));
        expect(pageText(page.control(haveProfileLabel).text), have);
        // RenderedOAuthForm accepts only a POST form.
        expect(
          page.form.action,
          page.uri.resolve('/api/auth/telegram/confirm'),
        );
        expect(
          pageText(document.body?.text),
          contains(hint(strings['signInsAndAccess']! as String)),
        );
      });
    }

    test('gets a ten-minute cookie only this site can read', () async {
      final page = await openInvited(
        await createInvite(),
        telegramPerson('tg-cookie'),
      );

      final cookie = page.cookie;
      expect(cookie.name, startsWith('__Host-'));
      expect(cookie.secure, isTrue);
      expect(cookie.httpOnly, isTrue);
      expect(cookie.path, '/');
      expect(cookie.domain, isNull);
      expect(cookie.maxAge, 600);
    });

    test('gets a page that is not stored and loads or runs nothing', () async {
      final page = await openInvited(
        await createInvite(),
        telegramPerson('tg-safe-page'),
      );

      expect(page.response.headers['cache-control'], 'no-store');
      _expectNoScriptsOrForeignUrls(page.document, page.uri);
    });

    test('sees the same page style as someone without an invite', () async {
      final page = await openInvited(
        await createInvite(),
        telegramPerson('tg-style'),
      );
      final uninvited = await TelegramSignIn.begin(fixture);
      final refusal = await uninvited.complete(telegramPerson('tg-style-none'));
      expect(refusal.statusCode, 403);

      List<String> styles(Document document) => [
        for (final style in document.querySelectorAll('style'))
          pageText(style.text),
      ];
      final expected = styles(html.parse(await refusal.readAsString()));
      expect(expected, isNotEmpty);
      expect(styles(page.document), expected);
    });

    test('cannot inject markup through the Telegram name', () async {
      const name = '<img src=x onerror=alert(1)>&"';
      final telegram = telegramPerson('tg-markup-name')
        ..claimOverrides['name'] = name;

      final page = await openInvited(await createInvite(), telegram);

      expect(page.document.querySelectorAll('img'), isEmpty);
      expect(page.markup, isNot(contains('<img')));
      _expectNoScriptsOrForeignUrls(page.document, page.uri);
    });

    test('confirms and gets one account, the invite and a session', () async {
      const subject = 'tg-confirmed';
      final invite = await createInvite();
      final before = await accountCount(fixture);
      final page = await openInvited(invite, telegramPerson(subject));

      final confirmed = await page.createProfile();

      expectRedirect(confirmed);
      final destination = location(confirmed);
      expect(destination.origin, fixture.origin);
      expect(destination.path, '/invite/$invite');
      expect(destination.queryParameters, containsPair('signed_in', '1'));
      expect(destination.queryParameters, containsPair('new', '1'));
      expect(await accountCount(fixture), before + 1);
      final [credential, account] = (await telegramCredentials(
        fixture,
        subject,
      )).single;
      expect(await claimantOf(invite), account);
      expect((await sessionRows(fixture)).single.skip(1), [
        account,
        credential,
      ]);
      expect(await signedInAccount(confirmed), account);
    });

    test('who submits the form again signs in to the same account', () async {
      const subject = 'tg-repeated';
      final invite = await createInvite();
      final before = await accountCount(fixture);
      final page = await openInvited(invite, telegramPerson(subject));

      final first = await page.createProfile();
      final second = await page.createProfile();

      final account = (await telegramCredentials(fixture, subject)).single.last;
      expect(await accountCount(fixture), before + 1);
      expect(await signedInAccount(first), account);
      expect(await signedInAccount(second), account);
      expectRedirect(second);
      expect(
        location(second).toString(),
        '${fixture.origin}/invite/$invite?signed_in=1',
      );
      expect(await claimantOf(invite), account);
    });

    test('who submits the form twice at once gets one account', () async {
      const subject = 'tg-simultaneous';
      final invite = await createInvite();
      final before = await accountCount(fixture);
      final page = await openInvited(invite, telegramPerson(subject));
      final form = page.form;

      final answers = await Future.wait([
        page.browser.fork().submit(form),
        page.browser.fork().submit(form),
      ]);

      expect(await accountCount(fixture), before + 1);
      final account = (await telegramCredentials(fixture, subject)).single.last;
      for (final answer in answers) {
        expectRedirect(answer);
        expect(location(answer).path, '/invite/$invite');
        expect(
          location(answer).queryParameters,
          containsPair('signed_in', '1'),
        );
        expect(await signedInAccount(answer), account);
      }
    });

    test(
      'who already has a profile goes back to a still open invite',
      () async {
        const subject = 'tg-changed-mind';
        final invite = await createInvite();
        final telegram = telegramPerson(subject);
        final page = await openInvited(invite, telegram);
        final before = await signUpRows(fixture);

        final back = await page.chooseExistingProfile();

        expectRedirect(back);
        expect(location(back).toString(), '${fixture.origin}/invite/$invite');
        expectConfirmationCleared(back, page.cookie.name);
        expectNoSessionCookie(back);
        expect(await signUpRows(fixture), before);
        expect(await claimantOf(invite), isNull);

        final later = await openInvited(invite, telegramPerson(subject));
        await later.createProfile();
        expect(
          await claimantOf(invite),
          (await telegramCredentials(fixture, subject)).single.last,
        );
      },
    );

    test('is asked only until the account exists', () async {
      const subject = 'tg-now-known';
      final invite = await createInvite();
      await (await openInvited(
        invite,
        telegramPerson(subject),
      )).createProfile();
      final accounts = await accountCount(fixture);
      final account = (await telegramCredentials(fixture, subject)).single.last;
      final nextInvite = await createInvite();
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/$nextInvite',
        invite: nextInvite,
      );

      final callback = await login.complete(telegramPerson(subject));

      expect(callback.statusCode, 302);
      expect(
        location(callback).toString(),
        '${fixture.origin}/invite/$nextInvite?signed_in=1',
      );
      expect(confirmationCookies(callback), isEmpty);
      expect(await signedInAccount(callback), account);
      expect(await accountCount(fixture), accounts);
    });

    test('is asked, while an unknown Google person is not', () async {
      const subject = 'google-not-asked';
      await openInvited(await createInvite(), telegramPerson('tg-not-google'));
      final before = await accountCount(fixture);
      final invite = await createInvite();
      final login = await GoogleSignIn.begin(
        fixture,
        returnTo: '/invite/$invite',
        invite: invite,
      );

      final callback = await login.complete(subject: subject);

      expect(callback.statusCode, 302);
      expect(location(callback).path, '/invite/$invite');
      expect(confirmationCookies(callback), isEmpty);
      expect(await accountCount(fixture), before + 1);
      expect(
        await signedInAccount(callback),
        (await googleAccounts(fixture, subject)).single,
      );
    });

    test('whose invite is used by someone else meanwhile gets no account, '
        'and nothing private is logged', () async {
      const subject = 'tg-too-late';
      const rivalSubject = 'tg-faster';
      final invite = await createInvite();
      final telegram = telegramPerson(subject);

      final (
        result: (:page, :before, :confirmed),
        :output,
      ) = await captureServerOutput(() async {
        final page = await openInvited(invite, telegram);
        final rival = await openInvited(invite, telegramPerson(rivalSubject));
        await rival.createProfile();
        final before = await signUpRows(fixture);
        return (
          page: page,
          before: before,
          confirmed: await page.createProfile(),
        );
      });

      if (confirmed.statusCode >= 300 && confirmed.statusCode < 400) {
        expect(
          location(confirmed).queryParameters,
          {'auth_error': 'telegram_failed'},
        );
      } else {
        expect(confirmed.statusCode, inInclusiveRange(400, 499));
        expect(confirmed.mimeType, 'text/html');
      }
      expectNoSessionCookie(confirmed);
      expect(await telegramCredentials(fixture, subject), isEmpty);
      expect(await signUpRows(fixture), before);
      expect(
        await claimantOf(invite),
        (await telegramCredentials(fixture, rivalSubject)).single.last,
      );
      expectNoTelegramSecrets(output, telegram, confirmation: page.cookie);
    });

    test('confirms without any secret or personal data logged', () async {
      const subject = 'tg-quiet-confirm';
      final invite = await createInvite();
      final telegram = telegramPerson(subject);

      final (result: page, :output) = await captureServerOutput(() async {
        final page = await openInvited(invite, telegram);
        await page.createProfile();
        return page;
      });

      expect(await telegramCredentials(fixture, subject), hasLength(1));
      expectNoTelegramSecrets(output, telegram, confirmation: page.cookie);
    });

    group('cannot confirm', () {
      /// Submits [form] from a browser holding [value] as the confirmation
      /// cookie of [page], or no such cookie.
      Future<Response> submitWith(
        TelegramConfirmation page, {
        required String? value,
        Map<String, List<String>>? fields,
      }) {
        final browser = EmailBrowser(fixture);
        if (value != null) {
          browser.receive(
            Response.ok(
              '',
              headers: {'set-cookie': '${page.cookie.name}=$value'},
            ),
          );
        }
        return browser.send(
          page.form.action,
          fields: fields ?? page.form.fields,
        );
      }

      Future<void> expectRefused(Future<Response> Function() confirm) async {
        final before = await signUpRows(fixture);
        expectSentToLandingAsFailed(await confirm());
        expect(await signUpRows(fixture), before);
      }

      /// [token] is refused with the rendered form, and also with each of its
      /// own claims as the form value.
      Future<void> expectForeignTokenRefused(
        TelegramConfirmation page,
        String token,
      ) async {
        final claims = JWT.decode(token).payload as Map<String, dynamic>;
        for (final value in [null, ...claims.values.whereType<String>()]) {
          await expectRefused(
            () => submitWith(
              page,
              value: token,
              fields: value == null
                  ? null
                  : {
                      for (final name in page.form.fields.keys) name: [value],
                    },
            ),
          );
        }
      }

      test('without the cookie', () async {
        final page = await openInvited(
          await createInvite(),
          telegramPerson('tg-no-cookie'),
        );
        await expectRefused(() => submitWith(page, value: null));
      });

      test('with a changed cookie', () async {
        final page = await openInvited(
          await createInvite(),
          telegramPerson('tg-changed-cookie'),
        );
        final value = page.cookie.value;
        final signature = value.lastIndexOf('.') + 1;
        final changed = value.replaceRange(
          signature,
          signature + 1,
          value[signature] == 'A' ? 'B' : 'A',
        );
        await expectRefused(() => submitWith(page, value: changed));
      });

      test('after ten minutes, but still can after nine', () async {
        const subject = 'tg-slow';
        final page = await openInvited(
          await createInvite(),
          telegramPerson(subject),
        );
        final now = DateTime.now();
        Future<Response> confirmAfter(Duration wait) => withClock(
          Clock.fixed(now.add(wait)),
          () => submitWith(page, value: page.cookie.value),
        );

        await expectRefused(
          () => confirmAfter(const Duration(minutes: 10, seconds: 5)),
        );

        expect(
          sessionCookie(await confirmAfter(const Duration(minutes: 9))),
          isNotEmpty,
        );
        expect(await telegramCredentials(fixture, subject), hasLength(1));
      });

      test('with a sign-in state cookie in its place', () async {
        final invite = await createInvite();
        final login = await TelegramSignIn.begin(
          fixture,
          returnTo: '/invite/$invite',
          invite: invite,
        );
        final page = await TelegramConfirmation.read(
          login.browser,
          await login.complete(telegramPerson('tg-state-instead')),
        );
        await expectForeignTokenRefused(
          page,
          stateCookies(login.start).single.value,
        );
      });

      test('with a Settings link token in its place', () async {
        final page = await openInvited(
          await createInvite(),
          telegramPerson('tg-link-instead'),
        );
        final link = await telegramLinkUrl(
          fixture,
          await fixture.session(user: _member),
        );
        await expectForeignTokenRefused(page, link.queryParameters['lt']!);
      });

      test('with a wrong, missing or borrowed form value', () async {
        final page = await openInvited(
          await createInvite(),
          telegramPerson('tg-wrong-value'),
        );
        final other = await openInvited(
          await createInvite(),
          telegramPerson('tg-other-form'),
        );
        final fields = page.form.fields;
        expect(fields, isNotEmpty, reason: 'the form carries a value');

        for (final wrong in [
          {
            for (final MapEntry(:key, :value) in fields.entries)
              key: [for (final item in value) '${item}x'],
          },
          {
            for (final key in fields.keys) key: [''],
          },
          <String, List<String>>{},
          other.form.fields,
        ]) {
          await expectRefused(
            () => submitWith(page, value: page.cookie.value, fields: wrong),
          );
        }
      });
    });

    test('has a cookie that is no sign-in state', () async {
      const subject = 'tg-cookie-as-state';
      final invite = await createInvite();
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/$invite',
        invite: invite,
      );
      final page = await TelegramConfirmation.read(
        login.browser,
        await login.complete(telegramPerson(subject)),
      );
      final before = await signUpRows(fixture);
      final replay = TelegramSignIn(
        EmailBrowser(fixture)..receive(
          Response.ok(
            '',
            headers: {
              'set-cookie':
                  '${stateCookies(login.start).single.name}='
                  '${page.cookie.value}',
            },
          ),
        ),
        login.start,
      );

      final callback = await replay.complete(telegramPerson(subject));

      expectRedirect(callback);
      expect(
        location(callback).queryParameters,
        {'auth_error': 'telegram_failed'},
      );
      expectNoSessionCookie(callback);
      expect(await signUpRows(fixture), before);
    });

    test('has a cookie that is no Settings link token', () async {
      final page = await openInvited(
        await createInvite(),
        telegramPerson('tg-cookie-as-link'),
      );
      final browser = signedInBrowser(
        fixture,
        await fixture.session(user: _member),
      );
      final before = await signUpRows(fixture);

      final start = await browser.send(
        browser
            .uri('/api/auth/telegram/link/start')
            .replace(queryParameters: {'lt': page.cookie.value}),
      );

      expectRedirect(start);
      expect(
        location(start).toString(),
        '${fixture.origin}/#/settings/sign-in-methods?linked=error',
      );
      expectNoSessionCookie(start);
      expect(await signUpRows(fixture), before);
    });
  });

  group('When invites are not required, an unknown Telegram person', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: setUpTelegramDatabase,
      );
    });
    setUp(resetSignIns);

    test('without an invite is asked, then joins under the Telegram '
        'name', () async {
      const subject = 'tg-open-sign-up';
      final before = await signUpRows(fixture);
      final accounts = await accountCount(fixture);

      final page = await TelegramConfirmation.open(
        fixture,
        telegramPerson(subject),
      );
      expectNoSessionCookie(page.response);
      expect(await signUpRows(fixture), before);

      final confirmed = await page.createProfile();

      expectRedirect(confirmed);
      expect(
        location(confirmed).toString(),
        '${fixture.origin}/invite/?signed_in=1&new=1',
      );
      expect(await accountCount(fixture), accounts + 1);
      final account = (await telegramCredentials(fixture, subject)).single.last;
      expect(await signedInAccount(confirmed), account);
      final profile = await fixture.query(
        'SELECT display_name FROM public."user" WHERE id = @account',
        {'account': account},
      );
      expect(profile.single.single, telegramName);
    });

    test('who submits the form twice at once gets one account', () async {
      const subject = 'tg-open-simultaneous';
      final before = await accountCount(fixture);
      final page = await TelegramConfirmation.open(
        fixture,
        telegramPerson(subject),
      );

      final answers = await Future.wait([
        page.browser.fork().submit(page.form),
        page.browser.fork().submit(page.form),
      ]);

      expect(await accountCount(fixture), before + 1);
      final account = (await telegramCredentials(fixture, subject)).single.last;
      for (final answer in answers) {
        expectRedirect(answer);
        expect(await signedInAccount(answer), account);
      }
    });

    for (final (route, begunAt, returnsTo) in [
      (
        'from an assistant authorization returns to it',
        _assistantReturn,
        _assistantReturn,
      ),
      (
        'from no page in particular goes to the landing page',
        _noReturn,
        _landing,
      ),
      ('from any other page goes to the landing page', _otherReturn, _landing),
    ]) {
      test('who already has a profile and came $route', () async {
        final resume = await openOAuthTransaction(fixture);
        final page = await TelegramConfirmation.open(
          fixture,
          telegramPerson('tg-back'),
          returnTo: begunAt(resume),
        );
        final before = await signUpRows(fixture);

        final back = await page.chooseExistingProfile();

        expectRedirect(back);
        expect(location(back), resume.resolve(returnsTo(resume)!));
        expectConfirmationCleared(back, page.cookie.name);
        expectNoSessionCookie(back);
        expect(await signUpRows(fixture), before);
      });
    }
  });
}

String? _assistantReturn(Uri resume) => returnTo(resume);
String? _noReturn(Uri resume) => null;
String? _otherReturn(Uri resume) => '/somewhere-else';
String? _landing(Uri resume) => '/';

void _expectNoScriptsOrForeignUrls(Document document, Uri page) {
  expect(document.querySelectorAll('script'), isEmpty);

  void expectOwnOrigin(String url) {
    final resolved = page.resolve(url.trim());
    if (resolved.hasAuthority) {
      expect(resolved.origin, page.origin, reason: url);
    }
  }

  void expectOwnCss(String css) {
    expect(css, isNot(contains('@import')));
    for (final match in RegExp(
      r'''url\(\s*["']?([^"')]*)''',
      caseSensitive: false,
    ).allMatches(css)) {
      expectOwnOrigin(match.group(1)!);
    }
  }

  for (final element in document.querySelectorAll('*')) {
    for (final MapEntry(:key, :value) in element.attributes.entries) {
      final name = '$key'.toLowerCase();
      expect(name, isNot(startsWith('on')), reason: element.outerHtml);
      expect(
        value.trim().toLowerCase(),
        isNot(startsWith('javascript:')),
        reason: element.outerHtml,
      );
      if (['src', 'action', 'formaction'].contains(name) ||
          (name == 'href' && element.localName == 'link')) {
        expectOwnOrigin(value);
      }
      if (name == 'style') expectOwnCss(value);
    }
    if (element.localName == 'style') expectOwnCss(element.text);
  }
}
