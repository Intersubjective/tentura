import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;

import 'package:tentura_server/domain/exception.dart';

/// Limit for one HTTP call to an OIDC provider.
const kOidcProviderCallTimeout = Duration(seconds: 10);

/// What to do with the `nonce` claim when a nonce is expected.
enum OidcNoncePolicy {
  /// The token must carry the expected nonce.
  required,

  /// A token without a nonce passes; one with a nonce must match.
  matchWhenPresent,
}

typedef _Jwk = ({JWTKey key, String? algorithm});

/// Verifies ID tokens of one OIDC provider against its published JWKS.
///
/// Keys are cached per instance and refetched once for an unknown `kid`.
class OidcIdTokenVerifier {
  OidcIdTokenVerifier({
    required this.jwksUri,
    required this.allowedIssuers,
    this.allowedAlgorithms,
  });

  final Uri jwksUri;

  final Set<String> allowedIssuers;

  /// When given, only JWKS keys published for one of these algorithms are
  /// read, and a token must be signed with the algorithm of its key.
  final List<String>? allowedAlgorithms;

  Map<String, _Jwk>? _jwksCache;

  /// Returns the claims of a valid [idToken].
  ///
  /// Throws [OidcStateMismatchException] for a wrong nonce and
  /// [OidcIdTokenInvalidException] for any other rejection. The nonce is not
  /// checked when [expectedNonce] is null.
  Future<Map<String, dynamic>> verify(
    String idToken, {
    required Set<String> allowedAudiences,
    required OidcNoncePolicy noncePolicy,
    String? expectedNonce,
  }) async {
    // Not `decode`: its errors quote the token.
    final header = JWT.tryDecode(idToken)?.header;
    final kid = header?['kid'] as String?;
    if (kid == null || kid.isEmpty) {
      throw const OidcIdTokenInvalidException();
    }
    final jwk = await _resolveJwk(kid);
    // The keys are already limited to the allowed algorithms, so equality also
    // keeps the token within the list.
    if (allowedAlgorithms != null && header?['alg'] != jwk.algorithm) {
      throw const OidcIdTokenInvalidException();
    }
    JWT jwt;
    try {
      jwt = JWT.verify(idToken, jwk.key);
    } catch (_) {
      throw const OidcIdTokenInvalidException();
    }
    final payload = jwt.payload as Map<String, dynamic>;
    final aud = payload['aud'];
    final audOk =
        (aud is String && allowedAudiences.contains(aud)) ||
        (aud is List && aud.any(allowedAudiences.contains));
    if (!audOk || !allowedIssuers.contains(payload['iss'])) {
      throw const OidcIdTokenInvalidException();
    }
    final nonce = payload['nonce'];
    final nonceMayBeAbsent = noncePolicy == OidcNoncePolicy.matchWhenPresent;
    if (expectedNonce != null &&
        nonce != expectedNonce &&
        !(nonce == null && nonceMayBeAbsent)) {
      throw const OidcStateMismatchException();
    }
    return payload;
  }

  Future<_Jwk> _resolveJwk(String kid) async {
    final cached = (_jwksCache ??= await _fetchJwks())[kid];
    if (cached != null) return cached;
    final refetched = (_jwksCache = await _fetchJwks())[kid];
    if (refetched == null) {
      throw const OidcIdTokenInvalidException();
    }
    return refetched;
  }

  Future<Map<String, _Jwk>> _fetchJwks() async {
    final response = await http
        .get(jwksUri)
        .timeout(
          kOidcProviderCallTimeout,
          onTimeout: () => throw const OidcIdTokenInvalidException(),
        );
    if (response.statusCode != 200) {
      throw const OidcIdTokenInvalidException();
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final keys = json['keys'] as List<dynamic>? ?? [];
    final out = <String, _Jwk>{};
    for (final raw in keys) {
      final jwk = raw as Map<String, dynamic>;
      final kid = jwk['kid'] as String?;
      if (kid == null) continue;
      final algorithm = jwk['alg'] as String?;
      // Skip before parsing: a key type we cannot read must not break the rest.
      if (allowedAlgorithms?.contains(algorithm) == false) continue;
      out[kid] = (key: JWTKey.fromJWK(jwk), algorithm: algorithm);
    }
    return out;
  }
}
