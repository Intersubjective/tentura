import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/service/oidc/oidc_id_token_verifier.dart';
import 'package:tentura_server/domain/exception.dart';

import 'oidc_token_test_support.dart';

final _jwksUri = Uri.https('provider.test', '/jwks.json');
const _issuer = 'https://provider.test';
const _clientId = 'client-1';
const _nonce = 'nonce-1';

void main() {
  late OidcTestKey rsa;
  late OidcTestKey otherRsa;
  late OidcTestKey ec;
  late OidcTestKey otherEc;
  late FakeJwksEndpoint jwks;

  setUpAll(() {
    rsa = OidcTestKey.rsa('rsa-1');
    otherRsa = OidcTestKey.rsa('rsa-2');
    ec = OidcTestKey.p256('ec-1');
    otherEc = OidcTestKey.p256('ec-2');
  });

  setUp(() {
    jwks = FakeJwksEndpoint(_jwksUri, [rsa.publicJwk, ec.publicJwk]);
  });

  OidcIdTokenVerifier verifier({
    List<String>? algorithms = const ['RS256', 'ES256'],
  }) => OidcIdTokenVerifier(
    jwksUri: _jwksUri,
    allowedIssuers: const {_issuer, 'provider.test'},
    allowedAlgorithms: algorithms,
  );

  /// A valid claim set. A null in [changes] removes that claim.
  Map<String, Object?> claims([Map<String, Object?> changes = const {}]) => {
    'iss': _issuer,
    'aud': _clientId,
    'sub': 'subject-1',
    'nonce': _nonce,
    'iat': epochSeconds(Duration.zero),
    'exp': epochSeconds(const Duration(hours: 1)),
    ...changes,
  }..removeWhere((_, value) => value == null);

  Future<Map<String, dynamic>> verify(
    String token, {
    OidcIdTokenVerifier? on,
    OidcNoncePolicy policy = OidcNoncePolicy.required,
  }) => jwks.serve(
    () async => (on ?? verifier()).verify(
      token,
      allowedAudiences: const {_clientId, 'client-2'},
      expectedNonce: _nonce,
      noncePolicy: policy,
    ),
  );

  final throwsInvalidToken = throwsA(isA<OidcIdTokenInvalidException>());
  final throwsNonceMismatch = throwsA(isA<OidcStateMismatchException>());

  group('ID token claims and signature', () {
    test('a valid RS256 token yields its claims', () async {
      final expected = claims();
      final payload = await verify(rsa.sign(expected));
      for (final MapEntry(:key, :value) in expected.entries) {
        expect(payload, containsPair(key, value));
      }
    });

    test('a valid ES256 token yields its claims', () async {
      final expected = claims();
      final payload = await verify(ec.sign(expected));
      for (final MapEntry(:key, :value) in expected.entries) {
        expect(payload, containsPair(key, value));
      }
    });

    test('an RS256 token signed by another key is rejected', () async {
      await expectLater(
        verify(otherRsa.sign(claims(), kid: rsa.kid)),
        throwsInvalidToken,
      );
    });

    test('an ES256 token signed by another key is rejected', () async {
      await expectLater(
        verify(otherEc.sign(claims(), kid: ec.kid)),
        throwsInvalidToken,
      );
    });

    test('every listed issuer is accepted', () async {
      final payload = await verify(rsa.sign(claims({'iss': 'provider.test'})));
      expect(payload['iss'], 'provider.test');
    });

    for (final issuer in ['https://other.test', '$_issuer.evil.test', null]) {
      test('issuer $issuer is rejected', () async {
        await expectLater(
          verify(rsa.sign(claims({'iss': issuer}))),
          throwsInvalidToken,
        );
      });
    }

    for (final audience in [
      'client-2',
      ['someone-else', _clientId],
    ]) {
      test('audience $audience is accepted', () async {
        final payload = await verify(rsa.sign(claims({'aud': audience})));
        expect(payload['aud'], audience);
      });
    }

    for (final audience in [
      'client-3',
      ['client-3', 'client-4'],
      null,
    ]) {
      test('audience $audience is rejected', () async {
        await expectLater(
          verify(rsa.sign(claims({'aud': audience}))),
          throwsInvalidToken,
        );
      });
    }

    test('an expired token is rejected', () async {
      final expired = claims({
        'iat': epochSeconds(const Duration(hours: -2)),
        'exp': epochSeconds(const Duration(hours: -1)),
      });
      await expectLater(verify(rsa.sign(expired)), throwsInvalidToken);
      await expectLater(verify(ec.sign(expired)), throwsInvalidToken);
    });

    test('a token without a kid header is rejected', () async {
      await expectLater(
        verify(rsa.sign(claims(), withKid: false)),
        throwsInvalidToken,
      );
    });
  });

  group('nonce policy', () {
    test('required: the same nonce passes', () async {
      final payload = await verify(rsa.sign(claims()));
      expect(payload['nonce'], _nonce);
    });

    test('required: a missing nonce is a mismatch', () async {
      await expectLater(
        verify(rsa.sign(claims({'nonce': null}))),
        throwsNonceMismatch,
      );
    });

    test('required: another nonce is a mismatch', () async {
      await expectLater(
        verify(rsa.sign(claims({'nonce': 'nonce-2'}))),
        throwsNonceMismatch,
      );
    });

    test('match when present: a missing nonce passes', () async {
      final payload = await verify(
        rsa.sign(claims({'nonce': null})),
        policy: OidcNoncePolicy.matchWhenPresent,
      );
      expect(payload['sub'], 'subject-1');
      expect(payload, isNot(contains('nonce')));
    });

    test('match when present: the same nonce passes', () async {
      final payload = await verify(
        rsa.sign(claims()),
        policy: OidcNoncePolicy.matchWhenPresent,
      );
      expect(payload['nonce'], _nonce);
    });

    test('match when present: another nonce is a mismatch', () async {
      await expectLater(
        verify(
          rsa.sign(claims({'nonce': 'nonce-2'})),
          policy: OidcNoncePolicy.matchWhenPresent,
        ),
        throwsNonceMismatch,
      );
    });
  });

  group('allowed algorithms', () {
    test('a key published for an unlisted algorithm is not used', () async {
      final rs384 = OidcTestKey.rsa('rs384', algorithm: JWTAlgorithm.RS384);
      jwks.keys = [rs384.publicJwk];
      final token = rs384.sign(claims());

      await expectLater(verify(token), throwsInvalidToken);
      // The same token is fine when its algorithm is listed.
      final payload = await verify(
        token,
        on: verifier(algorithms: ['RS384']),
      );
      expect(payload['sub'], 'subject-1');
    });

    test('an unlisted header algorithm is rejected for a listed key', () async {
      await expectLater(
        verify(rsa.sign(claims(), algorithm: JWTAlgorithm.RS384)),
        throwsInvalidToken,
      );
    });

    test('HS256 signed with the RSA public key is rejected', () async {
      final pem = rsaPublicKeyPem(rsa.publicJwk);
      // The PEM is the real public key, so this is the real attack.
      expect(
        JWT.verify(rsa.sign(claims()), RSAPublicKey(pem)).subject,
        'subject-1',
      );
      final forged = JWT(
        claims(),
        header: {'kid': rsa.kid},
      ).sign(SecretKey(pem));
      await expectLater(verify(forged), throwsInvalidToken);
    });

    test('HS256 is rejected even when the JWKS holds its secret', () async {
      final secret = SecretKey('a shared secret published by mistake');
      jwks.keys = [
        rsa.publicJwk,
        secret.toJWK(keyID: 'hmac', algorithm: JWTAlgorithm.HS256),
      ];
      final token = JWT(claims(), header: {'kid': 'hmac'}).sign(secret);
      await expectLater(verify(token), throwsInvalidToken);
    });

    test('a listed algorithm other than the one of its key is rejected',
        () async {
      await expectLater(
        verify(ec.sign(claims(), kid: rsa.kid)),
        throwsInvalidToken,
      );
    });

    test('a good signature does not excuse a key published for another '
        'listed algorithm', () async {
      jwks.keys = [
        {...rsa.publicJwk, 'alg': 'ES256'},
      ];
      await expectLater(verify(rsa.sign(claims())), throwsInvalidToken);
    });

    test('a key without an algorithm is not used', () async {
      jwks.keys = [
        {...rsa.publicJwk}..remove('alg'),
      ];
      await expectLater(verify(rsa.sign(claims())), throwsInvalidToken);
    });

    test('without a list, a key without an algorithm verifies', () async {
      jwks.keys = [
        {...rsa.publicJwk}..remove('alg'),
      ];
      final payload = await verify(
        rsa.sign(claims()),
        on: verifier(algorithms: null),
      );
      expect(payload['sub'], 'subject-1');
    });
  });

  group('JWKS with keys of other algorithms', () {
    late OidcTestKey k256;
    late OidcTestKey ed;

    setUpAll(() {
      k256 = OidcTestKey.secp256k1('k256-1');
      ed = OidcTestKey.ed25519('ed-1');
    });

    test('ES256K and Ed25519 keys do not stop an RS256 token', () async {
      jwks.keys = [k256.publicJwk, ed.publicJwk, rsa.publicJwk];
      final payload = await verify(rsa.sign(claims()));
      expect(payload['sub'], 'subject-1');
    });

    test('tokens signed by the ES256K and Ed25519 keys are rejected', () async {
      jwks.keys = [k256.publicJwk, ed.publicJwk, rsa.publicJwk];
      await expectLater(verify(k256.sign(claims())), throwsInvalidToken);
      await expectLater(verify(ed.sign(claims())), throwsInvalidToken);
    });

    test('unreadable keys of unlisted algorithms are ignored', () async {
      jwks.keys = [
        {'kid': 'x-1', 'alg': 'EdDSA', 'kty': 'OKP', 'crv': 'Ed448', 'x': 'AA'},
        {'kid': 'x-2', 'alg': 'ES256K', 'kty': 'EC', 'crv': 'unknown'},
        {'kid': 'x-3', 'alg': 'NEW', 'kty': 'NEW'},
        rsa.publicJwk,
      ];
      final payload = await verify(rsa.sign(claims()));
      expect(payload['sub'], 'subject-1');
    });
  });

  group('JWKS cache', () {
    test('two tokens with the same kid need one JWKS request', () async {
      final shared = verifier();
      final first = await verify(rsa.sign(claims()), on: shared);
      final second = await verify(
        rsa.sign(claims({'sub': 'subject-2'})),
        on: shared,
      );
      expect([first['sub'], second['sub']], ['subject-1', 'subject-2']);
      expect(jwks.gets, 1);
    });

    test('a rotated key is found with one more JWKS request', () async {
      final shared = verifier();
      await verify(rsa.sign(claims()), on: shared);
      expect(jwks.gets, 1);

      jwks.keys = [otherRsa.publicJwk];
      final payload = await verify(otherRsa.sign(claims()), on: shared);
      expect(payload['sub'], 'subject-1');
      expect(jwks.gets, 2);

      await verify(otherRsa.sign(claims()), on: shared);
      expect(jwks.gets, 2, reason: 'the refetched keys are cached');
    });

    test('an unknown kid on a warm cache is refetched once, then rejected',
        () async {
      final shared = verifier();
      await verify(rsa.sign(claims()), on: shared);
      expect(jwks.gets, 1);

      await expectLater(
        verify(rsa.sign(claims(), kid: 'unknown'), on: shared),
        throwsInvalidToken,
      );
      expect(jwks.gets, 2);
    });

    test('an unknown kid on a cold cache is refetched once, then rejected',
        () async {
      await expectLater(
        verify(rsa.sign(claims(), kid: 'unknown')),
        throwsInvalidToken,
      );
      expect(jwks.gets, 2);
    });

    test('a failed JWKS request rejects the token and is not cached', () async {
      final shared = verifier();
      jwks.statusCode = 503;
      await expectLater(
        verify(rsa.sign(claims()), on: shared),
        throwsInvalidToken,
      );

      jwks.statusCode = 200;
      final payload = await verify(rsa.sign(claims()), on: shared);
      expect(payload['sub'], 'subject-1');
    });
  });
}
