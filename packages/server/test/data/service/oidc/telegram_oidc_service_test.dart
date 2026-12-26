import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/service/oidc/telegram_oidc_service.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';

import '../../../support/fake_telegram_oidc.dart';
import 'oidc_token_test_support.dart';

const _id = FakeTelegramOidc.clientId;
const _secret = FakeTelegramOidc.clientSecret;

void main() {
  // Far enough from the real time that only the injected clock explains an
  // `iat` being accepted.
  final now = DateTime.fromMillisecondsSinceEpoch(
    (DateTime.timestamp().millisecondsSinceEpoch ~/ 1000 - 86400) * 1000,
    isUtc: true,
  );
  final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;

  late FakeTelegramOidc telegram;
  late TelegramOidcService service;

  setUp(() {
    telegram = FakeTelegramOidc(clock: () => now);
    service = TelegramOidcService(FakeTelegramOidc.env(), clock: () => now);
  });

  Future<OidcIdentity> exchange() => service.exchangeCode(
    code: FakeTelegramOidc.code,
    redirectUri: FakeTelegramOidc.redirectUri,
    codeVerifier: FakeTelegramOidc.codeVerifier,
    expectedNonce: FakeTelegramOidc.nonce,
  );

  Future<OidcIdentity> signIn([Map<String, Object?> claims = const {}]) {
    telegram.claimOverrides.addAll(claims);
    return telegram.serve(exchange);
  }

  final idTokenInvalid = throwsA(isA<OidcIdTokenInvalidException>());

  test('is the Telegram provider', () {
    expect(service, isA<OidcProviderPort>());
    expect(service.id, OidcProviderId.telegram);
  });

  group('configuration', () {
    for (final (id, secret, configured) in [
      (_id, _secret, true),
      (_id, '', false),
      ('', _secret, false),
      ('', '', false),
    ]) {
      test('with client id "$id" and secret "$secret" isConfigured is '
          '$configured', () {
        final service = TelegramOidcService(
          FakeTelegramOidc.env(id: id, secret: secret),
        );
        expect(service.isConfigured, configured);
      });

      if (configured) continue;
      test('with client id "$id" and secret "$secret" a code exchange is '
          'refused without any request', () async {
        service = TelegramOidcService(
          FakeTelegramOidc.env(id: id, secret: secret),
          clock: () => now,
        );
        await expectLater(
          signIn(),
          throwsA(isA<OidcProviderDisabledException>()),
        );
        expect(telegram.requests, isEmpty);
      });
    }
  });

  test('sends the browser to Telegram with exactly the code + PKCE '
      'parameters', () {
    final uri = service.buildAuthorizeUri(
      redirectUri: FakeTelegramOidc.redirectUri,
      state: 'state-token',
      codeChallenge: 'challenge',
      nonce: 'nonce-token',
    );

    expect(uri.origin, 'https://oauth.telegram.org');
    expect(uri.path, '/auth');
    expect(uri.queryParametersAll, {
      'client_id': [_id],
      'redirect_uri': [FakeTelegramOidc.redirectUri],
      'response_type': ['code'],
      'scope': ['openid profile'],
      'state': ['state-token'],
      'nonce': ['nonce-token'],
      'code_challenge': ['challenge'],
      'code_challenge_method': ['S256'],
    });
  });

  group('requests to Telegram', () {
    test('one token POST with the client in a Basic header and only the '
        'code grant fields in the form body', () async {
      await signIn();

      final post = telegram.tokenRequests.single;
      expect(post.method, 'POST');
      expect(post.url.toString(), 'https://oauth.telegram.org/token');
      expect(
        post.headers['content-type'],
        startsWith('application/x-www-form-urlencoded'),
      );
      expect(
        post.headers['authorization'],
        'Basic ${base64Encode(utf8.encode('$_id:$_secret'))}',
      );
      expect(post.bodyFields, {
        'grant_type': 'authorization_code',
        'code': FakeTelegramOidc.code,
        'redirect_uri': FakeTelegramOidc.redirectUri,
        'client_id': _id,
        'code_verifier': FakeTelegramOidc.codeVerifier,
      });
    });

    test('keys are read with one GET of the Telegram JWKS', () async {
      await signIn();

      final gets = telegram.requests.where((r) => r.method == 'GET');
      expect(gets.map((r) => r.url.toString()), [
        'https://oauth.telegram.org/.well-known/jwks.json',
      ]);
      expect(telegram.requests, hasLength(2));
    });
  });

  group('accepted ID tokens', () {
    test('signed with RS256', () async {
      final identity = await signIn();
      expect(identity.sub, FakeTelegramOidc.subject);
      expect(identity.name, 'Ada Lovelace');
    });

    test('signed with ES256', () async {
      telegram.signingKey = OidcTestKey.p256('telegram-es256');
      expect((await signIn()).sub, FakeTelegramOidc.subject);
    });

    test('without a nonce, although one was sent', () async {
      expect((await signIn({'nonce': null})).sub, FakeTelegramOidc.subject);
    });

    test('issued 60 seconds in the future', () async {
      final identity = await signIn({'iat': nowSeconds + 60});
      expect(identity.sub, FakeTelegramOidc.subject);
    });

    test('issued 660 seconds ago', () async {
      final identity = await signIn({'iat': nowSeconds - 660});
      expect(identity.sub, FakeTelegramOidc.subject);
    });
  });

  group('rejected ID tokens', () {
    for (final (description, claims) in <(String, Map<String, Object?>)>[
      ('from another issuer', {'iss': 'https://accounts.google.com'}),
      (
        'from an issuer that only starts like Telegram',
        {'iss': 'https://oauth.telegram.org/'},
      ),
      ('for another audience', {'aud': '7000000002'}),
      ('that has expired', {'exp': epochSeconds(const Duration(hours: -1))}),
      ('issued 661 seconds ago', {'iat': nowSeconds - 661}),
      ('issued 61 seconds in the future', {'iat': nowSeconds + 61}),
      ('without iat', {'iat': null}),
      ('with an iat that is not a number', {'iat': '$nowSeconds'}),
      ('without sub', {'sub': null}),
      ('with an empty sub', {'sub': ''}),
    ]) {
      test(description, () async {
        await expectLater(signIn(claims), idTokenInvalid);
      });
    }

    test(
      'signed with EdDSA, which is not allowed, even by a published key',
      () async {
        telegram.signingKey = OidcTestKey.ed25519('telegram-eddsa');
        await expectLater(signIn(), idTokenInvalid);
      },
    );

    test(
      'signed with ES256K, which is not allowed, even by a published key',
      () async {
        telegram.signingKey = OidcTestKey.secp256k1('telegram-es256k');
        await expectLater(signIn(), idTokenInvalid);
      },
    );

    test('whose header alg does not match its key', () async {
      telegram.headerAlg = 'ES256';
      await expectLater(signIn(), idTokenInvalid);
    });

    test('missing from a 200 token reply', () async {
      telegram.tokenBody = (_) => jsonEncode({'access_token': 'a'});
      await expectLater(signIn(), idTokenInvalid);
    });

    test('that is not a JWT', () async {
      telegram.tokenBody = (_) => jsonEncode({'id_token': 'not.a-jwt'});
      await expectLater(signIn(), idTokenInvalid);
    });

    test('with a different nonce is a state mismatch', () async {
      await expectLater(
        signIn({'nonce': 'another-nonce'}),
        throwsA(isA<OidcStateMismatchException>()),
      );
    });
  });

  group('token endpoint failures', () {
    for (final status in [201, 400, 500]) {
      test('status $status fails the exchange', () async {
        telegram.tokenStatus = status;
        await expectLater(
          signIn(),
          throwsA(isA<OidcTokenExchangeFailedException>()),
        );
      });
    }

    test('no answer fails the exchange after 10 seconds', () {
      telegram.tokenNeverAnswers = true;
      Object? error;
      var completed = false;

      fakeAsync((async) {
        unawaited(
          signIn().then<void>(
            (_) => completed = true,
            onError: (Object e) => error = e,
          ),
        );
        async.elapse(const Duration(milliseconds: 9999));
        expect(telegram.tokenRequests, hasLength(1));
        expect(completed, isFalse);
        expect(error, isNull, reason: 'still waiting just before 10 s');
        async.elapse(const Duration(milliseconds: 1));
      });

      expect(completed, isFalse);
      expect(error, isA<OidcTokenExchangeFailedException>());
    });
  });

  group('identity', () {
    test('has the Telegram id and @username as public data', () async {
      final identity = await signIn({'id': 123456789});

      expect(identity.publicData, {
        'telegramId': 123456789,
        'deviceLabel': '@ada',
      });
    });

    test('is keyed by sub, not id, and keeps neither picture nor '
        'phone', () async {
      final identity = await signIn({
        'sub': '1111222233334444',
        'id': 987654321,
        'picture': 'https://t.me/i/userpic/320/ada.jpg',
        'phone_number': '+15550100',
      });

      expect(identity.sub, '1111222233334444');
      expect(identity.publicData, {
        'telegramId': 987654321,
        'deviceLabel': '@ada',
      });
      expect(identity.name, 'Ada Lovelace');
      // Every field of the identity, so the picture link cannot be anywhere.
      for (final value in <Object?>[
        identity.sub,
        identity.name,
        identity.email,
        ...?identity.publicData?.keys,
        ...?identity.publicData?.values,
      ]) {
        expect('$value', isNot(contains('https://t.me/i/userpic')));
      }
    });

    test('has no email even when the token carries a verified one', () async {
      final identity = await signIn({
        'email': 'ada@example.test',
        'email_verified': true,
      });

      expect(identity.email, '');
      expect(identity.emailVerified, isFalse);
    });

    test('without an id claim still signs in, with no telegramId', () async {
      final identity = await signIn({'id': null});
      expect(identity.sub, FakeTelegramOidc.subject);
      expect(identity.publicData, {'deviceLabel': '@ada'});
    });

    for (final (description, username) in <(String, String?)>[
      ('no username', null),
      ('an empty username', ''),
      ('a blank username', '   '),
    ]) {
      test('with $description has only telegramId as public data', () async {
        final identity = await signIn({'preferred_username': username});
        expect(identity.publicData, {
          'telegramId': FakeTelegramOidc.telegramId,
        });
      });
    }

    for (final (description, username, label) in [
      ('control characters', 'a\u0007\nda', '@a da'),
      ('more than 64 characters', 'u' * 80, '@${'u' * 63}'),
    ]) {
      test(
        'a username with $description is cleaned as a device label',
        () async {
          expect(
            AccountCredentialEntity.normalizeDeviceLabel('@$username'),
            label,
          );
          final identity = await signIn({'preferred_username': username});
          expect(identity.publicData, {
            'telegramId': FakeTelegramOidc.telegramId,
            'deviceLabel': label,
          });
        },
      );
    }
  });

  group('name', () {
    const family = '👨‍👩‍👧';
    for (final (description, claim, expected) in <(String, String?, String)>[
      ('is trimmed', '  Ada  ', 'Ada'),
      ('of two letters is kept', 'Al', 'Al'),
      ('of 32 letters is kept', 'a' * 32, 'a' * 32),
      ('of 129 letters is cut to 32', 'a' * 129, 'a' * 32),
      ('is trimmed before it is cut', '${' ' * 10}${'a' * 40}', 'a' * 32),
      ('drops an emoji that would be split', '${'a' * 31}😀b', 'a' * 31),
      ('keeps an emoji that just fits', '${'a' * 30}😀b', '${'a' * 30}😀'),
      ('drops a joined emoji whole', '${'a' * 28}${family}b', 'a' * 28),
      ('that is missing becomes New member', null, 'New member'),
      ('that is empty becomes New member', '', 'New member'),
      ('that is blank becomes New member', '   ', 'New member'),
    ]) {
      test(description, () async {
        final identity = await signIn({'name': claim});
        expect(identity.name, expected);
        expect(identity.name.length, lessThanOrEqualTo(32));
      });
    }
  });

  group('secrets and personal data stay out of errors and logs', () {
    const name = 'Zebulon Quixote';
    const username = 'zq_hidden_user';
    const telegramId = 987654321987;
    const subject = '5550001112223334';

    setUp(
      () => telegram.claimOverrides.addAll({
        'name': name,
        'preferred_username': username,
        'id': telegramId,
        'sub': subject,
      }),
    );

    /// Runs a code exchange and returns its error, if any, with everything it
    /// logged, printed or threw.
    Future<(Object?, String)> run() async {
      final output = StringBuffer();
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final records = Logger.root.onRecord.listen(
        (r) => output.writeln('$r ${r.object} ${r.error} ${r.stackTrace}'),
      );
      Object? error;
      try {
        await runZoned(
          () => telegram.serve(exchange),
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => output.writeln(line),
          ),
        );
      } on Object catch (e) {
        error = e;
        output.writeln(
          e is ExceptionBase ? '$e ${e.description}' : e.toString(),
        );
      } finally {
        // Awaiting this would never return under a fake clock.
        unawaited(records.cancel());
        Logger.root.level = level;
      }
      return (error, output.toString());
    }

    void expectNothingLeaked(String output, String idToken) {
      for (final value in [
        _secret,
        base64Encode(utf8.encode('$_id:$_secret')),
        FakeTelegramOidc.code,
        idToken,
        ...idToken.split('.'),
        name,
        username,
        '$telegramId',
        subject,
      ]) {
        expect(output, isNot(contains(value)));
      }
    }

    /// A reply that repeats the request and the user's data.
    String echo(String body, String idToken) =>
        '{"request":"$body","client_secret":"$_secret","id_token":"$idToken",'
        '"name":"$name","username":"$username","id":$telegramId,'
        '"sub":"$subject"';

    test('when the token endpoint refuses and echoes them', () async {
      final idToken = telegram.idToken();
      telegram
        ..tokenStatus = 400
        ..tokenBody = (request) =>
            '${echo(request.body, idToken)},'
            '"authorization":"${request.headers['authorization']}"}';

      final (error, output) = await run();

      expect(error, isA<OidcTokenExchangeFailedException>());
      expectNothingLeaked(output, idToken);
    });

    test('when a 200 token reply is not JSON and contains them', () async {
      final idToken = telegram.idToken();
      telegram.tokenBody = (request) => echo(request.body, idToken);

      final (error, output) = await run();

      expect(
        error,
        anyOf(
          isA<OidcTokenExchangeFailedException>(),
          isA<OidcIdTokenInvalidException>(),
        ),
      );
      expectNothingLeaked(output, idToken);
    });

    test('when the token endpoint times out', () {
      telegram.tokenNeverAnswers = true;
      final idToken = telegram.idToken();
      (Object?, String)? result;

      fakeAsync((async) {
        unawaited(run().then((value) => result = value));
        async.elapse(const Duration(seconds: 11));
      });

      expect(result?.$1, isA<OidcTokenExchangeFailedException>());
      expectNothingLeaked(result!.$2, idToken);
    });

    for (final (description, claims) in <(String, Map<String, Object?>)>[
      ('another audience', {'aud': '7000000002'}),
      ('another nonce', {'nonce': 'another-nonce'}),
    ]) {
      test('when an ID token with $description is rejected', () async {
        telegram.claimOverrides.addAll(claims);

        final (error, output) = await run();

        expect(error, isA<ExceptionBase>());
        expectNothingLeaked(output, telegram.lastIdToken!);
      });
    }

    test('when the exchange succeeds', () async {
      final (error, output) = await run();

      expect(error, isNull);
      expectNothingLeaked(output, telegram.lastIdToken!);
    });
  });
}
