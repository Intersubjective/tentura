@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_email_test_support.dart'
    show EmailBrowser, expectNoSessionCookie, sessionCookie;
import 'oauth_google_test_support.dart' show accountCount, oauthBrowserAccount;
import 'oauth_telegram_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_SIGN_IN_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_sign_in',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  group('With Google and Telegram on and invites required', () {
    late OAuthAuthorizeFixture fixture;
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) =>
            setUpTelegramDatabase(target, needInvite: true, google: true),
      );
    });
    setUp(() async {
      await fixture.reset();
      await fixture.query('DELETE FROM public.account_session');
    });

    Future<String> createInvite() async =>
        (await getIt<InvitationCase>().create(
          userId: oauthBrowserAccount,
          addresseeName: 'New member',
        )).id;

    test('start sends the browser to Telegram with PKCE and a state', () async {
      final login = await TelegramSignIn.begin(fixture);

      final query = expectTelegramAuthorize(login.start).queryParameters;
      expect(query['client_id'], FakeTelegramOidc.clientId);
      expect(
        query['redirect_uri'],
        '${fixture.origin}/api/auth/telegram/callback',
      );
      expect(query['response_type'], 'code');
      expect(query['state'], isNotEmpty);
      expect(query['nonce'], isNotEmpty);
      expect(query['code_challenge'], isNotEmpty);
      expect(query['code_challenge_method'], 'S256');
      final cookie = stateCookies(login.start).single;
      expect(cookie.name, '__Host-tentura_oauth');
      expect(cookie.value, isNotEmpty);
    });

    test('each start goes to its own provider and callback', () async {
      final browser = EmailBrowser(fixture);
      final google = await browser.send(browser.uri('/api/auth/google/start'));
      final telegram = await browser.send(
        browser.uri('/api/auth/telegram/start'),
      );

      expect(google.statusCode, 302);
      final googleUri = Uri.parse(google.headers['location']!);
      expect(googleUri.host, 'accounts.google.com');
      expect(
        googleUri.queryParameters['redirect_uri'],
        '${fixture.origin}/api/auth/google/callback',
      );
      expect(
        expectTelegramAuthorize(telegram).queryParameters['redirect_uri'],
        '${fixture.origin}/api/auth/telegram/callback',
      );
    });

    test('a known Telegram person gets a session and the app root, with no '
        'secret or Telegram personal data logged', () async {
      const subject = 'tg-known';
      const credential = 'CtelegramKnown';
      await addTelegramCredential(
        fixture,
        id: credential,
        account: oauthBrowserAccount,
        subject: subject,
      );
      final before = await accountCount(fixture);
      final telegram = telegramPerson(subject);

      final (result: (login, callback), :output) = await captureServerOutput(
        () async {
          final login = await TelegramSignIn.begin(fixture);
          return (login, await login.complete(telegram));
        },
      );

      expect(callback.statusCode, 302);
      expect(callback.headers['location'], '${fixture.origin}/');
      expect(sessionCookie(callback), isNotEmpty);
      final session = (await sessionRows(fixture)).single;
      expect(session.skip(1), [oauthBrowserAccount, credential]);
      expect(await accountCount(fixture), before);

      expectNoTelegramSecrets(output, telegram);

      final exchange = telegram.tokenRequests.single.bodyFields;
      expect(exchange['code'], FakeTelegramOidc.code);
      final challenge = base64Url
          .encode(
            sha256.convert(ascii.encode(exchange['code_verifier']!)).bytes,
          )
          .replaceAll('=', '');
      expect(
        challenge,
        expectTelegramAuthorize(login.start).queryParameters['code_challenge'],
      );
    });

    test(
      'a new Telegram person with an invite joins, connected to the inviter',
      () async {
        const subject = 'tg-invited';
        final invite = await createInvite();
        final before = await accountCount(fixture);
        final login = await TelegramSignIn.begin(
          fixture,
          returnTo: '/invite/$invite',
          invite: invite,
        );

        final confirmation = await TelegramConfirmation.read(
          login.browser,
          await login.complete(telegramPerson(subject)),
        );
        final callback = await confirmation.createProfile();

        expect(callback.statusCode, anyOf(302, 303));
        final location = Uri.parse(callback.headers['location']!);
        expect(location.origin, fixture.origin);
        expect(location.path, '/invite/$invite');
        expect(location.queryParameters, containsPair('signed_in', '1'));
        expect(location.queryParameters, containsPair('new', '1'));
        expect(sessionCookie(callback), isNotEmpty);

        expect(await accountCount(fixture), before + 1);
        final [credential, account] = (await telegramCredentials(
          fixture,
          subject,
        )).single;
        expect(account, isNot(oauthBrowserAccount));
        expect((await sessionRows(fixture)).single.skip(1), [
          account,
          credential,
        ]);
        final claim = await fixture.query(
          'SELECT invited_id FROM public.invitation WHERE id = @id',
          {'id': invite},
        );
        expect(claim.single.single, account);
        final connections = await fixture.query(
          'SELECT subject, object FROM public.vote_user WHERE amount > 0 '
          'AND (subject = @account OR object = @account)',
          {'account': account},
        );
        expect(
          connections.map((row) => row.toList()),
          unorderedEquals([
            [oauthBrowserAccount, account],
            [account, oauthBrowserAccount],
          ]),
        );
      },
    );

    test('a new Telegram person without an invite is refused', () async {
      const subject = 'tg-uninvited';
      final before = await accountCount(fixture);
      final telegram = telegramPerson(subject);
      final login = await TelegramSignIn.begin(fixture);

      final callback = await login.complete(telegram);

      expect(telegram.tokenRequests, hasLength(1));
      expect(callback.statusCode, 403);
      expect(callback.mimeType, 'text/html');
      expectNoSessionCookie(callback);
      expect(confirmationCookies(callback), isEmpty);
      expect(await accountCount(fixture), before);
      expect(await telegramCredentials(fixture, subject), isEmpty);
      expect(await sessionRows(fixture), isEmpty);
    });

    test('cancelling at Telegram returns to the invite page', () async {
      final telegram = telegramPerson('tg-cancelled');
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/abc',
        invite: 'abc',
      );

      final callback = await login.returnWith(telegram, {
        'error': 'access_denied',
      });

      expect(callback.statusCode, 302);
      expect(
        callback.headers['location'],
        '${fixture.origin}/invite/abc?auth_error=telegram_cancelled',
      );
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), isEmpty);
      expect(telegram.requests, isEmpty);
    });

    test('a failed code exchange returns to the invite page', () async {
      const subject = 'tg-exchange-failed';
      final telegram = telegramPerson(subject)..tokenStatus = 400;
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/abc',
        invite: 'abc',
      );

      final callback = await login.complete(telegram);

      expect(telegram.tokenRequests, hasLength(1));
      expect(callback.statusCode, 302);
      expect(
        callback.headers['location'],
        '${fixture.origin}/invite/abc?auth_error=telegram_failed',
      );
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), isEmpty);
      expect(await telegramCredentials(fixture, subject), isEmpty);
    });

    for (final (started, returned) in [
      ('google', 'telegram'),
      ('telegram', 'google'),
    ]) {
      test(
        'a sign-in started with $started is refused at the $returned callback',
        () async {
          const subject = 'tg-mixed-up';
          final browser = EmailBrowser(fixture);
          final start = await browser.send(
            browser.uri('/api/auth/$started/start'),
          );
          expect(start.statusCode, 302);
          expect(stateCookies(start).single.value, isNotEmpty);
          final authorize = Uri.parse(
            start.headers['location']!,
          ).queryParameters;
          // Telegram would accept this code, so only the state stops it.
          final telegram = telegramPerson(subject)
            ..claimOverrides['nonce'] = authorize['nonce'];

          final callback = await telegram.serve(
            () => browser.send(
              browser
                  .uri('/api/auth/$returned/callback')
                  .replace(
                    queryParameters: {
                      'code': FakeTelegramOidc.code,
                      'state': authorize['state'],
                    },
                  ),
            ),
          );

          expect(callback.statusCode, 302);
          expect(
            callback.headers['location'],
            '${fixture.origin}/?auth_error=${returned}_failed',
          );
          expectStateCookieCleared(callback);
          expectNoSessionCookie(callback);
          expect(await sessionRows(fixture), isEmpty);
          expect(telegram.requests, isEmpty);
        },
      );
    }

    test('a Telegram callback is logged with its code redacted', () async {
      final login = await TelegramSignIn.begin(fixture);

      final (result: _, :output) = await captureServerOutput(
        () => login.complete(telegramPerson('tg-request-log')),
      );

      final lines = output.where(
        (line) => line.contains('/api/auth/telegram/callback'),
      );
      expect(lines, hasLength(1), reason: 'captured: $output');
      expect(lines.single, contains('code=<redacted>'));
      expect(output.join('\n'), isNot(contains(FakeTelegramOidc.code)));
    });

    test('a sign-up logs no secret or Telegram personal data', () async {
      const subject = 'tg-quiet-sign-up';
      final invite = await createInvite();
      final telegram = telegramPerson(subject);

      final (
        result: (confirmation, callback),
        :output,
      ) = await captureServerOutput(() async {
        final confirmation = await TelegramConfirmation.open(
          fixture,
          telegram,
          returnTo: '/invite/$invite',
          invite: invite,
        );
        return (confirmation, await confirmation.createProfile());
      });

      expect(sessionCookie(callback), isNotEmpty);
      expect(await telegramCredentials(fixture, subject), hasLength(1));
      expectNoTelegramSecrets(
        output,
        telegram,
        confirmation: confirmation.cookie,
      );
    });

    for (final (failure, prepare)
        in <(String, void Function(FakeTelegramOidc))>[
          (
            'an error reply quoting the request and the token',
            (telegram) => telegram
              ..tokenStatus = 400
              ..tokenBody = (request) => jsonEncode({
                'error': 'invalid_grant',
                'request': request.body,
                'authorization': request.headers['authorization'],
                'id_token': telegram.idToken(),
                'name': telegramName,
                'username': telegramUsername,
                'id': telegramNumericId,
              }),
          ),
          (
            'an ID token issued for another sign-in',
            (telegram) => telegram.claimOverrides['nonce'] = 'another-sign-in',
          ),
        ]) {
      test('a code exchange failing with $failure logs no secret or Telegram '
          'personal data', () async {
        final telegram = telegramPerson('tg-quiet-failure');
        prepare(telegram);
        final login = await TelegramSignIn.begin(fixture);

        final (result: callback, :output) = await captureServerOutput(
          () => login.complete(telegram),
        );

        expect(
          callback.headers['location'],
          '${fixture.origin}/?auth_error=telegram_failed',
        );
        expectNoTelegramSecrets(output, telegram);
      });
    }
  });

  for (final (:on, :off, :offLabel, :host) in [
    (
      on: 'google',
      off: 'telegram',
      offLabel: 'Telegram',
      host: 'accounts.google.com',
    ),
    (
      on: 'telegram',
      off: 'google',
      offLabel: 'Google',
      host: 'oauth.telegram.org',
    ),
  ]) {
    group('With only $on on', () {
      late OAuthAuthorizeFixture fixture;
      setUpAll(() async {
        fixture = await OAuthAuthorizeFixture.start(
          target,
          setUpDatabase: (target) => setUpTelegramDatabase(
            target,
            google: on == 'google',
            telegram: on == 'telegram',
          ),
        );
      });

      test('$on starts and $off answers that it is not configured', () async {
        final browser = EmailBrowser(fixture);

        final started = await browser.send(browser.uri('/api/auth/$on/start'));
        expect(started.statusCode, 302);
        final authorize = Uri.parse(started.headers['location']!);
        expect(authorize.host, host);
        expect(
          authorize.queryParameters['redirect_uri'],
          '${fixture.origin}/api/auth/$on/callback',
        );

        final refused = await browser.send(browser.uri('/api/auth/$off/start'));
        expect(refused.statusCode, 503);
        expect(
          await refused.readAsString(),
          '$offLabel OAuth is not configured',
        );
      });
    });
  }
}
