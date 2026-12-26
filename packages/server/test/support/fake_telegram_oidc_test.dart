import 'dart:async';
import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/data/service/oidc/telegram_oidc_service.dart';

import '../data/service/oidc/oidc_token_test_support.dart';
import 'fake_telegram_oidc.dart';

void main() {
  late FakeTelegramOidc telegram;

  setUp(() => telegram = FakeTelegramOidc());

  Future<http.Response> postToken() =>
      telegram.serve(() => http.post(FakeTelegramOidc.tokenUri));

  Future<JWT> issuedToken() async {
    final body = jsonDecode((await postToken()).body) as Map<String, dynamic>;
    return JWT.decode(body['id_token'] as String);
  }

  test('by default a Telegram code exchange through it succeeds', () async {
    final service = TelegramOidcService(FakeTelegramOidc.env());

    final identity = await telegram.serve(
      () => service.exchangeCode(
        code: FakeTelegramOidc.code,
        redirectUri: FakeTelegramOidc.redirectUri,
        codeVerifier: FakeTelegramOidc.codeVerifier,
        expectedNonce: FakeTelegramOidc.nonce,
      ),
    );

    expect(identity.sub, FakeTelegramOidc.subject);
    expect(telegram.requests.map((request) => request.url), [
      FakeTelegramOidc.tokenUri,
      FakeTelegramOidc.jwksUri,
    ]);
  });

  test('signs with a generated RS256 key that it publishes', () async {
    final token = await issuedToken();
    final jwks = await telegram.serve(
      () => http.get(FakeTelegramOidc.jwksUri),
    );
    final published =
        ((jsonDecode(jwks.body) as Map<String, dynamic>)['keys']
                    as List<dynamic>)
                .single
            as Map<String, dynamic>;

    expect(token.header?['alg'], 'RS256');
    expect(published['kid'], token.header?['kid']);
    expect(
      () => JWT.verify(telegram.lastIdToken!, JWTKey.fromJWK(published)),
      returnsNormally,
    );
  });

  test('a claim can be overridden or removed', () async {
    telegram.claimOverrides.addAll({'sub': 'other', 'nonce': null, 'iat': 5});

    final claims = (await issuedToken()).payload as Map<String, dynamic>;

    expect(claims['sub'], 'other');
    expect(claims['iat'], 5);
    expect(claims, isNot(contains('nonce')));
  });

  test('the header alg can be overridden', () async {
    telegram.headerAlg = 'EdDSA';

    expect((await issuedToken()).header?['alg'], 'EdDSA');
  });

  test('the token endpoint can refuse', () async {
    telegram.tokenStatus = 400;

    expect((await postToken()).statusCode, 400);
  });

  test('the token endpoint can never answer', () {
    telegram.tokenNeverAnswers = true;
    var answered = false;

    fakeAsync((async) {
      unawaited(postToken().then((_) => answered = true));
      async.elapse(const Duration(minutes: 5));
    });

    expect(telegram.tokenRequests, hasLength(1));
    expect(answered, isFalse);
  });

  test('a request to any other URL throws', () async {
    await expectLater(
      telegram.serve(
        () => http.get(Uri.parse('https://oauth.telegram.org/auth')),
      ),
      throwsStateError,
    );
  });

  test('a key of another algorithm can sign the token', () async {
    telegram.signingKey = OidcTestKey.p256('telegram-es256');

    expect((await issuedToken()).header?['alg'], 'ES256');
  });
}
