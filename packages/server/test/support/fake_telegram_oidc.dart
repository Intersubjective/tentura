import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:injectable/injectable.dart' show Environment;

import 'package:tentura_server/env.dart';

import '../data/service/oidc/oidc_token_test_support.dart';

/// Telegram's OpenID Connect token and JWKS endpoints, answered in-process.
///
/// By default an exchange succeeds: the token endpoint returns an RS256 ID
/// token for [clientId] carrying [nonce] and the claims of a sample user.
/// A request to any other URL throws, so nothing reaches the network.
final class FakeTelegramOidc {
  FakeTelegramOidc({DateTime Function()? clock})
    : clock = clock ?? DateTime.timestamp;

  static const clientId = '7000000001';
  static const clientSecret = 'fake-telegram-client-secret';
  static const code = 'fake-telegram-code';
  static const codeVerifier = 'fake-telegram-code-verifier';
  static const nonce = 'fake-telegram-nonce';
  static const redirectUri = 'https://app.example/api/auth/telegram/callback';
  static const subject = 'fake-telegram-subject';
  static const telegramId = 123456789;

  static final tokenUri = Uri.parse('https://oauth.telegram.org/token');
  static final jwksUri = Uri.parse(
    'https://oauth.telegram.org/.well-known/jwks.json',
  );

  /// An [Env] with the Telegram login settings this fake expects.
  static Env env({String id = clientId, String secret = clientSecret}) => Env(
    environment: Environment.test,
    telegramLoginClientId: id,
    telegramLoginClientSecret: secret,
  );

  /// The RS256 key published by default, generated once per test process.
  static final OidcTestKey rsaKey = OidcTestKey.rsa('telegram-rs256');

  /// Time the default `iat` and `exp` claims are relative to.
  final DateTime Function() clock;

  /// Key that signs the ID token.
  OidcTestKey signingKey = rsaKey;

  /// What the JWKS endpoint publishes; null publishes [signingKey].
  List<Map<String, dynamic>>? publishedKeys;

  /// Changes to the default claims. A null value removes that claim.
  final Map<String, Object?> claimOverrides = {};

  /// Replaces `alg` in the token header without signing again.
  String? headerAlg;

  /// Status of the token endpoint.
  int tokenStatus = 200;

  /// Replaces the body of the token reply.
  String Function(http.Request request)? tokenBody;

  /// Makes the token endpoint never answer.
  bool tokenNeverAnswers = false;

  /// Every request received, in order.
  final List<http.Request> requests = [];

  /// The last ID token handed out.
  String? lastIdToken;

  Iterable<http.Request> get tokenRequests =>
      requests.where((request) => request.url == tokenUri);

  Future<T> serve<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(handle));

  /// Builds the ID token the token endpoint returns next.
  String idToken() {
    final now = clock().millisecondsSinceEpoch ~/ 1000;
    // `exp` is checked against the real clock by the JWT library.
    final realNow = DateTime.timestamp().millisecondsSinceEpoch ~/ 1000;
    final claims = <String, Object?>{
      'iss': 'https://oauth.telegram.org',
      'aud': clientId,
      'sub': subject,
      'id': telegramId,
      'nonce': nonce,
      'name': 'Ada Lovelace',
      'preferred_username': 'ada',
      'iat': now,
      'exp': realNow + 3600,
      ...claimOverrides,
    }..removeWhere((_, value) => value == null);
    final token = signingKey.sign(claims, stampIssuedAt: false);
    if (headerAlg case final alg?) {
      final parts = token.split('.');
      final header =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
              )
              as Map<String, dynamic>;
      header['alg'] = alg;
      parts[0] = base64Url
          .encode(utf8.encode(jsonEncode(header)))
          .replaceAll('=', '');
      return lastIdToken = parts.join('.');
    }
    return lastIdToken = token;
  }

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    if (request.method == 'POST' && request.url == tokenUri) {
      if (tokenNeverAnswers) return Completer<http.Response>().future;
      final body =
          tokenBody?.call(request) ?? jsonEncode({'id_token': idToken()});
      return http.Response.bytes(utf8.encode(body), tokenStatus);
    }
    if (request.method == 'GET' && request.url == jwksUri) {
      return http.Response(
        jsonEncode({
          'keys': publishedKeys ?? [signingKey.publicJwk],
        }),
        200,
      );
    }
    throw StateError('Unexpected request: ${request.method} ${request.url}');
  }
}
