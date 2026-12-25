import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/service/oidc/google_oidc_service.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/env.dart';

import 'oidc_token_test_support.dart';

const _clientId = 'test-client-id.apps.googleusercontent.com';
const _iosClientId = 'test-ios-client-id.apps.googleusercontent.com';
const _clientSecret = 'test-client-secret';
const _code = 'test-authorization-code';
const _nonce = 'test-nonce';
const _redirectUri = 'https://app.example/api/auth/google/callback';
final _tokenUri = Uri.parse('https://oauth2.googleapis.com/token');
final _jwksUri = Uri.parse('https://www.googleapis.com/oauth2/v3/certs');

GoogleOidcService _service({
  String clientSecret = _clientSecret,
  String iosClientId = _iosClientId,
}) => GoogleOidcService(
  Env(
    environment: Environment.test,
    googleClientId: _clientId,
    googleClientSecret: clientSecret,
    googleIosClientId: iosClientId,
  ),
);

void main() {
  group('GoogleOidcService.buildAuthorizeUri', () {
    late GoogleOidcService service;

    setUp(() {
      service = GoogleOidcService(
        Env(
          environment: Environment.test,
          googleClientId: 'test-client-id.apps.googleusercontent.com',
          googleClientSecret: 'test-secret',
        ),
      );
    });

    test('includes prompt=select_account for account chooser', () {
      final uri = service.buildAuthorizeUri(
        redirectUri: 'https://app.example/api/auth/google/callback',
        state: 'state-token',
        codeChallenge: 'challenge',
        nonce: 'nonce-token',
      );

      expect(uri.queryParameters['prompt'], 'select_account');
      expect(uri.queryParameters['client_id'], 'test-client-id.apps.googleusercontent.com');
      expect(uri.queryParameters['redirect_uri'],
          'https://app.example/api/auth/google/callback');
    });

    test('sends the full authorization code + PKCE request to Google', () {
      final uri = service.buildAuthorizeUri(
        redirectUri: _redirectUri,
        state: 'state-token',
        codeChallenge: 'challenge',
        nonce: 'nonce-token',
      );

      expect(uri.origin, 'https://accounts.google.com');
      expect(uri.path, '/o/oauth2/v2/auth');
      expect(uri.queryParametersAll, {
        'client_id': [_clientId],
        'redirect_uri': [_redirectUri],
        'response_type': ['code'],
        'scope': ['openid email profile'],
        'state': ['state-token'],
        'nonce': ['nonce-token'],
        'code_challenge': ['challenge'],
        'code_challenge_method': ['S256'],
        'prompt': ['select_account'],
      });
    });
  });

  test('GoogleOidcService identifies itself as google', () {
    expect(_service().id, OidcProviderId.google);
  });

  group('GoogleOidcService tokens', () {
    late OidcTestKey key;
    late OidcTestKey otherKey;
    late FakeJwksEndpoint jwks;

    setUpAll(() {
      key = OidcTestKey.rsa('google-1');
      otherKey = OidcTestKey.rsa('google-2');
    });

    setUp(() => jwks = FakeJwksEndpoint(_jwksUri, [key.publicJwk]));

    /// A valid Google claim set. A null in [changes] removes that claim.
    Map<String, Object?> claims([Map<String, Object?> changes = const {}]) => {
      'iss': 'https://accounts.google.com',
      'aud': _clientId,
      'sub': 'google-subject',
      'nonce': _nonce,
      'email': 'ada@example.test',
      'email_verified': true,
      'name': 'Ada Lovelace',
      'picture': 'https://example.test/ada.png',
      'exp': epochSeconds(const Duration(hours: 1)),
      ...changes,
    }..removeWhere((_, value) => value == null);

    const identity = OidcIdentity(
      sub: 'google-subject',
      email: 'ada@example.test',
      name: 'Ada Lovelace',
      emailVerified: true,
      publicData: {
        'picture': 'https://example.test/ada.png',
        'email_verified': true,
      },
    );

    Future<OidcIdentity> exchange(GoogleOidcService service) =>
        service.exchangeCode(
          code: _code,
          redirectUri: _redirectUri,
          codeVerifier: 'test-verifier',
          expectedNonce: _nonce,
        );

    /// Google's endpoints, with [tokenReply] answering the token POST.
    MockClient google(Future<http.Response> Function(http.Request) tokenReply) =>
        MockClient(
          (request) => request.url == _tokenUri
              ? tokenReply(request)
              : jwks.handle(request),
        );

    Future<http.Response> tokenResponse(String idToken) async =>
        http.Response(jsonEncode({'id_token': idToken}), 200);

    test('exchangeCode posts the code and returns the identity', () async {
      final posts = <http.Request>[];
      final result = await http.runWithClient(
        () => exchange(_service()),
        () => google((request) {
          posts.add(request);
          return tokenResponse(key.sign(claims()));
        }),
      );

      expect(result, identity);
      expect(posts, hasLength(1));
      expect(posts.single.method, 'POST');
      expect(posts.single.bodyFields, {
        'grant_type': 'authorization_code',
        'code': _code,
        'redirect_uri': _redirectUri,
        'client_id': _clientId,
        'client_secret': _clientSecret,
        'code_verifier': 'test-verifier',
      });
    });

    for (final nonce in ['another-nonce', null]) {
      test('exchangeCode rejects an ID token with nonce $nonce', () async {
        await expectLater(
          http.runWithClient(
            () => exchange(_service()),
            () => google(
              (_) => tokenResponse(key.sign(claims({'nonce': nonce}))),
            ),
          ),
          throwsA(isA<OidcStateMismatchException>()),
        );
      });
    }

    for (final audience in [_clientId, _iosClientId]) {
      for (final issuer in [
        'https://accounts.google.com',
        'accounts.google.com',
      ]) {
        test('verifyIdToken accepts aud $audience from $issuer', () async {
          final result = await jwks.serve(
            () => _service().verifyIdToken(
              key.sign(claims({'aud': audience, 'iss': issuer})),
              expectedNonce: _nonce,
            ),
          );
          expect(result, identity);
        });
      }
    }

    for (final change in [
      {'aud': 'someone-else.apps.googleusercontent.com'},
      {'iss': 'https://accounts.example.test'},
      {'sub': null},
    ]) {
      test('verifyIdToken rejects a token with $change', () async {
        await expectLater(
          jwks.serve(
            () async => _service().verifyIdToken(key.sign(claims(change))),
          ),
          throwsA(isA<OidcIdTokenInvalidException>()),
        );
      });
    }

    test('an empty aud is rejected when no iOS client is configured', () async {
      await expectLater(
        jwks.serve(
          () async => _service(
            iosClientId: '',
          ).verifyIdToken(key.sign(claims({'aud': ''}))),
        ),
        throwsA(isA<OidcIdTokenInvalidException>()),
      );
    });

    for (final nonce in ['any-nonce', null]) {
      test('verifyIdToken without expectedNonce accepts nonce $nonce',
          () async {
        final result = await jwks.serve(
          () => _service().verifyIdToken(key.sign(claims({'nonce': nonce}))),
        );
        expect(result, identity);
      });
    }

    test('verifyIdToken works without a client secret', () async {
      final service = _service(clientSecret: '');
      expect(service.isConfigured, isFalse);
      final result = await jwks.serve(
        () => service.verifyIdToken(key.sign(claims())),
      );
      expect(result, identity);
    });

    test('verifyIdToken accepts a Google key that names no algorithm',
        () async {
      jwks.keys = [
        {...key.publicJwk}..remove('alg'),
      ];
      final result = await jwks.serve(
        () => _service().verifyIdToken(key.sign(claims())),
      );
      expect(result, identity);
    });

    /// Runs [call] against [client] on a fake clock: it must still wait just
    /// before 10 seconds and fail at 10 seconds. Returns the error.
    Object errorAtTenSeconds(
      Future<OidcIdentity> Function() call,
      Future<http.Response> Function(http.Request) client,
    ) {
      Object? error;
      var requests = 0;
      var completed = false;
      fakeAsync((async) {
        http.runWithClient(
          () => unawaited(
            call().then<void>(
              (_) => completed = true,
              onError: (Object e) => error = e,
            ),
          ),
          () => MockClient((request) {
            requests++;
            return client(request);
          }),
        );
        async.elapse(const Duration(milliseconds: 9999));
        expect(requests, greaterThan(0), reason: 'the provider was called');
        expect(completed, isFalse);
        expect(error, isNull, reason: 'still waiting just before 10 s');
        async.elapse(const Duration(milliseconds: 1));
      });
      expect(completed, isFalse);
      expect(error, isNotNull, reason: 'the call gives up at 10 s');
      return error!;
    }

    /// Collects everything logged or printed while [body] runs.
    Future<(Object, String)> errorAndOutput(
      FutureOr<Object> Function() body,
    ) async {
      final output = StringBuffer();
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final records = Logger.root.onRecord.listen(
        (r) => output.writeln('$r ${r.object} ${r.error}'),
      );
      try {
        final error = await runZoned(
          () async => body(),
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => output.writeln(line),
          ),
        );
        return (error, output.toString());
      } finally {
        await records.cancel();
        Logger.root.level = level;
      }
    }

    Future<Object> errorOf(
      Future<OidcIdentity> Function() call,
      http.Client client,
    ) async {
      try {
        await http.runWithClient(call, () => client);
      } on Object catch (error) {
        return error;
      }
      fail('the call should have failed');
    }

    Future<http.Response> never(http.Request _) =>
        Completer<http.Response>().future;

    void expectNoSecrets(Object error, String output, [String? idToken]) {
      final texts = {
        'exception': error is ExceptionBase
            ? '$error ${error.description}'
            : '$error',
        'output': output,
      };
      for (final MapEntry(key: name, value: text) in texts.entries) {
        for (final secret in [
          _clientSecret,
          _code,
          ?idToken,
          ...?idToken?.split('.'),
        ]) {
          expect(text, isNot(contains(secret)), reason: name);
        }
      }
    }

    test('a token request without an answer fails after 10 seconds', () async {
      final service = _service();
      final (error, output) = await errorAndOutput(
        () => errorAtTenSeconds(() => exchange(service), never),
      );
      expect(error, isA<OidcTokenExchangeFailedException>());
      expectNoSecrets(error, output);
    });

    test('a JWKS request without an answer fails after 10 seconds', () async {
      final service = _service();
      final idToken = key.sign(claims());
      final (error, output) = await errorAndOutput(
        () => errorAtTenSeconds(() => service.verifyIdToken(idToken), never),
      );
      expect(error, isA<OidcIdTokenInvalidException>());
      expectNoSecrets(error, output, idToken);
    });

    test('a JWKS request without an answer ends a code exchange after '
        '10 seconds', () async {
      final service = _service();
      final idToken = key.sign(claims());
      final (error, output) = await errorAndOutput(
        () => errorAtTenSeconds(
          () => exchange(service),
          (request) =>
              request.url == _tokenUri ? tokenResponse(idToken) : never(request),
        ),
      );
      expect(error, isA<OidcIdTokenInvalidException>());
      expectNoSecrets(error, output, idToken);
    });

    test('a refused token request reveals no secret, code or token', () async {
      final service = _service();
      final idToken = key.sign(claims());
      final (error, output) = await errorAndOutput(
        () => errorOf(
          () => exchange(service),
          google(
            (request) async => http.Response(
              jsonEncode({
                'error': 'invalid_grant',
                'request': request.body,
                'id_token': idToken,
              }),
              400,
            ),
          ),
        ),
      );
      expect(error, isA<OidcTokenExchangeFailedException>());
      expectNoSecrets(error, output, idToken);
    });

    test('a rejected ID token reveals no secret, code or token', () async {
      final service = _service();
      final idToken = otherKey.sign(claims(), kid: key.kid);
      final (error, output) = await errorAndOutput(
        () => errorOf(
          () => exchange(service),
          google((_) => tokenResponse(idToken)),
        ),
      );
      expect(error, isA<OidcIdTokenInvalidException>());
      expectNoSecrets(error, output, idToken);
    });

    final unreadableReplies = <String, String Function(String)>{
      'not JSON': (idToken) => 'id_token=$idToken',
      'cut-off JSON': (idToken) => '{"id_token":"$idToken"',
      'not a JSON object': (idToken) => jsonEncode([idToken]),
      'JSON with a non-string id_token': (idToken) => jsonEncode({
        'id_token': [idToken],
      }),
    };
    for (final MapEntry(key: name, value: body) in unreadableReplies.entries) {
      test('a token reply that is $name is rejected without leaking it',
          () async {
        final service = _service();
        final idToken = key.sign(claims());
        final (error, output) = await errorAndOutput(
          () => errorOf(
            () => exchange(service),
            google((_) async => http.Response(body(idToken), 200)),
          ),
        );
        expect(error, isA<OidcIdTokenInvalidException>());
        expectNoSecrets(error, output, idToken);
      });
    }
  });
}
