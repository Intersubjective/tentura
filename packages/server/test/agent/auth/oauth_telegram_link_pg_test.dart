@Tags(['pg'])
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/pg_test_public_keys.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_email_test_support.dart'
    show EmailBrowser, expectNoSessionCookie, sessionCookie;
import 'oauth_google_test_support.dart' show googleTestClientId;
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

  Future<TelegramSignIn> beginLink(BrowserSession session) async {
    final browser = signedInBrowser(fixture, session);
    return TelegramSignIn(
      browser,
      await browser.send(await telegramLinkUrl(fixture, session)),
    );
  }

  String linked(String status) =>
      '${fixture.origin}/#/settings/sign-in-methods?linked=$status';

  Future<String> bearerOf(String account) async =>
      bearerFor(fixture, await fixture.session(user: account));

  Future<Response> credentialsApi(
    String method,
    String bearer, [
    String path = '',
  ]) async => fixture.api(
    Request(
      method,
      Uri.parse('${fixture.origin}/api/v2/accounts/me/credentials$path'),
      headers: {'authorization': 'Bearer $bearer'},
    ),
  );

  /// The list the app reads, as sent and decoded.
  Future<
    ({String raw, List<Map<String, Object?>> credentials, Object? linkable})
  >
  signInMethods(String bearer) async {
    final response = await credentialsApi('GET', bearer);
    final raw = await response.readAsString();
    expect(response.statusCode, 200, reason: raw);
    final body = jsonDecode(raw) as Map<String, Object?>;
    return (
      raw: raw,
      credentials: (body['credentials']! as List).cast<Map<String, Object?>>(),
      linkable: body['linkableProviders'],
    );
  }

  /// Signs in with the Telegram identity [subject] and returns the id of the
  /// session this created.
  Future<String> signInWithTelegram(String subject) async {
    final login = await TelegramSignIn.begin(fixture);
    final callback = await login.complete(telegramPerson(subject));
    expect(sessionCookie(callback), isNotEmpty);
    final rows = await fixture.query(
      'SELECT s.id::text FROM public.account_session s '
      'JOIN public.account_credential c ON c.id = s.credential_id '
      'WHERE c.identifier = @subject',
      {'subject': subject},
    );
    return rows.single.single! as String;
  }

  Future<bool> isRevoked(String sessionId) async {
    final rows = await fixture.query(
      'SELECT revoked_at IS NOT NULL FROM public.account_session '
      'WHERE id::text = @id',
      {'id': sessionId},
    );
    return rows.single.single! as bool;
  }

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
        final response = await telegramLinkIntent(fixture, bearer: bearer);
        expect(response.statusCode, 401);
      });
    }

    test('the link address leads its own account to Telegram', () async {
      final session = await fixture.session(user: _account);

      final url = await telegramLinkUrl(fixture, session);

      expect(url.origin, fixture.origin);
      expect(url.path, '/api/auth/telegram/link/start');
      expect(url.queryParameters.keys, ['lt']);
      expect(url.queryParameters['lt'], isNotEmpty);
      final start = await signedInBrowser(fixture, session).send(url);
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
        final url = await telegramLinkUrl(
          fixture,
          await fixture.session(user: _account),
        );
        final browser = signedInBrowser(
          fixture,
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
      final url = await telegramLinkUrl(
        fixture,
        await fixture.session(user: _account),
      );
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

    test('with only Telegram set up, an account that has not linked it is told '
        'Telegram can be linked', () async {
      final list = await signInMethods(await bearerOf(_account));

      expect(list.credentials, isEmpty);
      expect(list.linkable, ['oidc:telegram']);
    });

    test('a linked Telegram is listed by its username, and the list exposes '
        'no Telegram id and no client credentials', () async {
      const subject = 'tg-list-linked';
      final session = await fixture.session(user: _account);
      final link = await beginLink(session);
      final callback = await link.complete(telegramPerson(subject));
      expect(callback.headers['location'], linked('telegram'));

      final list = await signInMethods(await bearerFor(fixture, session));

      final telegram = list.credentials.singleWhere(
        (c) => c['type'] == 'oidc:telegram',
      );
      expect(telegram['deviceLabel'], '@$telegramUsername');
      for (final secret in [
        'telegramId',
        '$telegramNumericId',
        FakeTelegramOidc.clientId,
        FakeTelegramOidc.clientSecret,
      ]) {
        expect(list.raw, isNot(contains(secret)));
      }
      expect(list.linkable, ['oidc:telegram']);
    });

    test('removing Telegram deletes it and ends only the sessions it signed '
        'in, while it stays offered for linking', () async {
      const subject = 'tg-remove';
      const credential = 'CtelegramRemove';
      await addTelegramCredential(
        fixture,
        id: credential,
        account: _account,
        subject: subject,
      );
      await fixture.query(
        'INSERT INTO public.account_credential '
        '(id, account_id, type, identifier) '
        "VALUES ('CdeviceKept', @account, 'ed25519_device', 'device-kept')",
        {'account': _account},
      );
      final telegramSession = await signInWithTelegram(subject);
      final other = await fixture.session(user: _account);
      final bearer = await bearerFor(fixture, other);

      final response = await credentialsApi('DELETE', bearer, '/$credential');

      expect(response.statusCode, 200);
      expect(await telegramCredentials(fixture, subject), isEmpty);
      expect(await isRevoked(telegramSession), isTrue);
      expect(await isRevoked(other.id), isFalse);
      final list = await signInMethods(bearer);
      expect([for (final c in list.credentials) c['id']], ['CdeviceKept']);
      expect(list.linkable, ['oidc:telegram']);
    });

    test('Telegram as the only sign-in method cannot be removed and keeps its '
        'session', () async {
      const subject = 'tg-remove-last';
      const credential = 'CtelegramLast';
      await addTelegramCredential(
        fixture,
        id: credential,
        account: _account,
        subject: subject,
      );
      final telegramSession = await signInWithTelegram(subject);
      final bearer = await bearerOf(_account);
      final sessions = await sessionRows(fixture);

      final response = await credentialsApi('DELETE', bearer, '/$credential');

      expect(response.statusCode, 409);
      expect(await telegramCredentials(fixture, subject), [
        [credential, _account],
      ]);
      expect(await isRevoked(telegramSession), isFalse);
      expect(await sessionRows(fixture), sessions);
      final list = await signInMethods(bearer);
      expect([for (final c in list.credentials) c['id']], [credential]);
      expect(list.linkable, ['oidc:telegram']);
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
      final bearer = await bearerFor(
        fixture,
        await fixture.session(user: _account),
      );
      await expectNotConfigured(
        await telegramLinkIntent(fixture, bearer: bearer),
      );
    });

    test('with no provider set up nothing can be linked, and a stored '
        'Telegram sign-in is still listed', () async {
      await addTelegramCredential(
        fixture,
        id: 'CtelegramStored',
        account: _account,
        subject: 'tg-stored',
      );

      final list = await signInMethods(await bearerOf(_account));

      expect(list.credentials.single, containsPair('type', 'oidc:telegram'));
      expect(list.linkable, <Object?>[]);
    });
  });

  group('With only Google settings', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) =>
            setUpTelegramDatabase(target, google: true, telegram: false),
      );
      await addMembers();
    });

    test('Google is the only provider that can be linked', () async {
      final list = await signInMethods(await bearerOf(_account));

      expect(list.linkable, ['oidc:google']);
    });
  });

  group('With Google and Telegram settings', () {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) => setUpTelegramDatabase(target, google: true),
      );
      await addMembers();
    });

    test('both providers can be linked, before and after the account links '
        'Telegram, and no client credentials are exposed', () async {
      final session = await fixture.session(user: _account);
      final bearer = await bearerFor(fixture, session);

      final before = await signInMethods(bearer);
      expect(before.linkable, ['oidc:google', 'oidc:telegram']);

      final link = await beginLink(session);
      final callback = await link.complete(telegramPerson('tg-both'));
      expect(callback.headers['location'], linked('telegram'));

      final after = await signInMethods(bearer);
      expect(
        after.credentials.map((c) => c['type']),
        contains('oidc:telegram'),
      );
      expect(after.linkable, ['oidc:google', 'oidc:telegram']);
      for (final secret in [
        googleTestClientId,
        'fake-google-client-secret',
        FakeTelegramOidc.clientId,
        FakeTelegramOidc.clientSecret,
      ]) {
        expect(before.raw, isNot(contains(secret)));
        expect(after.raw, isNot(contains(secret)));
      }
    });
  });
}
