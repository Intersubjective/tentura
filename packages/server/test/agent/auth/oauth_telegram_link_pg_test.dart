@Tags(['pg'])
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_email_test_support.dart' show EmailBrowser, expectNoSessionCookie;
import 'oauth_telegram_test_support.dart';

// Bearer tokens are accepted only for ids in the production format.
const _account = 'Ua1a1a1a1a1a1';
const _otherAccount = 'Ub2b2b2b2b2b2';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_LINK_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_link',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;

  Future<void> addMembers() async {
    for (final (slot, id) in [_account, _otherAccount].indexed) {
      await fixture.query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @id, @key)',
        {'id': id, 'key': pgTestPublicKey('telegramlink', slot + 1)},
      );
    }
  }

  EmailBrowser signedInBrowser(BrowserSession session) =>
      EmailBrowser(fixture)
        ..receive(Response.ok('', headers: {'set-cookie': session.cookie}));

  /// The bearer token the app gets for [session].
  Future<String> bearerFor(BrowserSession session) async {
    final response = await fixture.api(
      Request(
        'POST',
        Uri.parse('${fixture.origin}/api/v2/session/access-token'),
        headers: {'cookie': session.cookie},
      ),
    );
    expect(response.statusCode, 200);
    final body =
        jsonDecode(await response.readAsString()) as Map<String, Object?>;
    return body['access_token']! as String;
  }

  Future<Response> linkIntent({String? bearer}) async => fixture.api(
    Request(
      'POST',
      Uri.parse('${fixture.origin}/api/auth/telegram/link/intent'),
      headers: {if (bearer != null) 'authorization': 'Bearer $bearer'},
    ),
  );

  /// The link address the app opens for the account of [session].
  Future<Uri> linkUrl(BrowserSession session) async {
    final response = await linkIntent(bearer: await bearerFor(session));
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return Uri.parse(
      (jsonDecode(body) as Map<String, Object?>)['url']! as String,
    );
  }

  Future<TelegramSignIn> beginLink(BrowserSession session) async {
    final browser = signedInBrowser(session);
    return TelegramSignIn(browser, await browser.send(await linkUrl(session)));
  }

  String linked(String status) =>
      '${fixture.origin}/#/settings/sign-in-methods?linked=$status';

  group('Linking Telegram in Settings', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: setUpTelegramDatabase,
      );
      await addMembers();
    });
    setUp(() async {
      await fixture.query('DELETE FROM public.account_session');
      await fixture.query('DELETE FROM public.account_credential');
    });

    for (final (name, bearer) in [
      ('without a bearer token', null),
      ('with an invalid bearer token', 'not-a-token'),
    ]) {
      test('$name no link address is given', () async {
        final response = await linkIntent(bearer: bearer);
        expect(response.statusCode, 401);
      });
    }

    test('the link address leads its own account to Telegram', () async {
      final session = await fixture.session(user: _account);

      final url = await linkUrl(session);

      expect(url.origin, fixture.origin);
      expect(url.path, '/api/auth/telegram/link/start');
      expect(url.queryParameters.keys, ['lt']);
      expect(url.queryParameters['lt'], isNotEmpty);
      final start = await signedInBrowser(session).send(url);
      expectTelegramAuthorize(start);
    });

    test('a free Telegram identity is added without a new session', () async {
      const subject = 'tg-link-free';
      final session = await fixture.session(user: _account);
      final before = await sessionRows(fixture);
      final link = await beginLink(session);

      final callback = await link.complete(telegramPerson(subject));

      expect(callback.statusCode, 302);
      expect(callback.headers['location'], linked('telegram'));
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), before);
      final credential = (await telegramCredentials(fixture, subject)).single;
      expect(credential.last, _account);
    });

    test('an identity of another account stays with its owner', () async {
      const subject = 'tg-link-taken';
      const credential = 'CtelegramTaken';
      await addTelegramCredential(
        fixture,
        id: credential,
        account: _otherAccount,
        subject: subject,
      );
      final session = await fixture.session(user: _account);
      final before = await sessionRows(fixture);
      final link = await beginLink(session);

      final callback = await link.complete(telegramPerson(subject));

      expect(callback.statusCode, 302);
      expect(callback.headers['location'], linked('conflict'));
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), before);
      expect(await telegramCredentials(fixture, subject), [
        [credential, _otherAccount],
      ]);
    });

    test(
      'a link address opened in a session of another account is refused',
      () async {
        final url = await linkUrl(await fixture.session(user: _account));
        final browser = signedInBrowser(
          await fixture.session(user: _otherAccount),
        );
        final before = await sessionRows(fixture);
        final telegram = telegramPerson('tg-link-wrong-session');

        final start = await telegram.serve(() => browser.send(url));

        expect(start.statusCode, 302);
        expect(start.headers['location'], linked('error'));
        expectNoSessionCookie(start);
        expect(await sessionRows(fixture), before);
        expect(telegram.requests, isEmpty);
      },
    );

    test('a link address alone, without a session, starts no link', () async {
      final url = await linkUrl(await fixture.session(user: _account));
      final before = await sessionRows(fixture);
      final telegram = telegramPerson('tg-link-no-session');

      final start = await telegram.serve(() => EmailBrowser(fixture).send(url));

      expect(
        start.headers['location'] ?? '',
        isNot(contains('oauth.telegram.org')),
      );
      expect(
        stateCookies(start).where((cookie) => cookie.value.isNotEmpty),
        isEmpty,
      );
      expectNoSessionCookie(start);
      expect(await sessionRows(fixture), before);
      expect(telegram.requests, isEmpty);
    });

    test('linking logs no secret or Telegram personal data', () async {
      const subject = 'tg-link-quiet';
      final session = await fixture.session(user: _account);
      final telegram = telegramPerson(subject);

      final (result: callback, :output) = await captureServerOutput(
        () async => (await beginLink(session)).complete(telegram),
      );

      expect(callback.headers['location'], linked('telegram'));
      expect(await telegramCredentials(fixture, subject), hasLength(1));
      expectNoTelegramSecrets(output, telegram);
    });
  });

  group('Without Telegram settings', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) =>
            setUpTelegramDatabase(target, telegram: false),
      );
      await addMembers();
    });

    Future<void> expectNotConfigured(Response response) async {
      expect(response.statusCode, 503);
      expect(await response.readAsString(), 'Telegram OAuth is not configured');
    }

    for (final path in ['start', 'link/start', 'callback']) {
      test('GET /api/auth/telegram/$path is unavailable', () async {
        final browser = EmailBrowser(fixture);
        await expectNotConfigured(
          await browser.send(browser.uri('/api/auth/telegram/$path')),
        );
      });
    }

    test('a signed-in member cannot ask for a link address', () async {
      final bearer = await bearerFor(await fixture.session(user: _account));
      await expectNotConfigured(await linkIntent(bearer: bearer));
    });
  });
}
