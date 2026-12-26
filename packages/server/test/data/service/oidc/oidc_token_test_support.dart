import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart' as pc;

/// A freshly generated signing key and the public JWK a provider would publish
/// for it.
final class OidcTestKey {
  OidcTestKey._(this.kid, this.algorithm, this._private, this.publicJwk);

  factory OidcTestKey.rsa(
    String kid, {
    JWTAlgorithm algorithm = JWTAlgorithm.RS256,
  }) {
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          _secureRandom(),
        ),
      );
    final pair = generator.generateKeyPair();
    return OidcTestKey._(kid, algorithm, RSAPrivateKey.raw(pair.privateKey), {
      ...RSAPublicKey.raw(pair.publicKey).toJWK(keyID: kid),
      'alg': algorithm.name,
    });
  }

  factory OidcTestKey.p256(String kid) =>
      OidcTestKey._ec(kid, 'prime256v1', JWTAlgorithm.ES256);

  factory OidcTestKey.secp256k1(String kid) =>
      OidcTestKey._ec(kid, 'secp256k1', JWTAlgorithm.ES256K);

  factory OidcTestKey._ec(String kid, String curve, JWTAlgorithm algorithm) {
    final generator = pc.ECKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.ECKeyGeneratorParameters(pc.ECDomainParameters(curve)),
          _secureRandom(),
        ),
      );
    final pair = generator.generateKeyPair();
    return OidcTestKey._(kid, algorithm, ECPrivateKey.raw(pair.privateKey), {
      ...ECPublicKey.raw(pair.publicKey).toJWK(keyID: kid),
      'alg': algorithm.name,
    });
  }

  factory OidcTestKey.ed25519(String kid) {
    final private = EdDSAPrivateKey(_randomBytes(32));
    return OidcTestKey._(
      kid,
      JWTAlgorithm.EdDSA,
      private,
      private.toJWK(keyID: kid)..remove('d'),
    );
  }

  final String kid;
  final JWTAlgorithm algorithm;
  final JWTKey _private;
  final Map<String, dynamic> publicJwk;

  /// Signs [claims]. [kid] and [algorithm] override what the header says and
  /// how the token is signed; [withKid] false leaves the `kid` header out.
  /// The signed `iat` is the current time, replacing any in [claims], unless
  /// [stampIssuedAt] is false.
  String sign(
    Map<String, Object?> claims, {
    String? kid,
    bool withKid = true,
    JWTAlgorithm? algorithm,
    bool stampIssuedAt = true,
  }) => JWT(
    {...claims},
    header: withKid ? {'kid': kid ?? this.kid} : null,
  ).sign(
    _private,
    algorithm: algorithm ?? this.algorithm,
    noIssueAt: !stampIssuedAt,
  );
}

/// The PEM text of an RSA public JWK: what an attacker uses as the HMAC secret
/// in an RS256 -> HS256 confusion attack.
String rsaPublicKeyPem(Map<String, dynamic> jwk) {
  BigInt number(String field) => BigInt.parse(
    base64Url
        .decode(base64Url.normalize(jwk[field] as String))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join(),
    radix: 16,
  );
  final key = ASN1Sequence(
    elements: [ASN1Integer(number('n')), ASN1Integer(number('e'))],
  ).encode();
  final info = ASN1Sequence(
    elements: [
      ASN1Sequence(
        elements: [
          ASN1ObjectIdentifier.fromIdentifierString('1.2.840.113549.1.1.1'),
          ASN1Null(),
        ],
      ),
      ASN1BitString(stringValues: key),
    ],
  ).encode();
  final body = base64.encode(info).replaceAllMapped(
    RegExp('.{1,64}'),
    (line) => '${line[0]}\n',
  );
  return '-----BEGIN PUBLIC KEY-----\n$body-----END PUBLIC KEY-----';
}

/// `exp` / `iat` values relative to now, in seconds since the epoch.
int epochSeconds(Duration fromNow) =>
    DateTime.timestamp().add(fromNow).millisecondsSinceEpoch ~/ 1000;

/// A provider JWKS endpoint that counts its GETs. Any other request fails.
final class FakeJwksEndpoint {
  FakeJwksEndpoint(this.uri, this.keys);

  final Uri uri;

  /// What the next GET publishes.
  List<Map<String, dynamic>> keys;

  int statusCode = 200;
  int gets = 0;

  Future<T> serve<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(handle));

  Future<http.Response> handle(http.Request request) async {
    if (request.method != 'GET' || request.url != uri) {
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    }
    gets++;
    return http.Response(jsonEncode({'keys': keys}), statusCode);
  }
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List.generate(length, (_) => random.nextInt(256)),
  );
}

pc.SecureRandom _secureRandom() =>
    pc.FortunaRandom()..seed(pc.KeyParameter(_randomBytes(32)));
