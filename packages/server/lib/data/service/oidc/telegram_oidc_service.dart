import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:http/http.dart' as http;

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';
import 'package:tentura_server/env.dart';

import 'oidc_id_token_verifier.dart';

/// Telegram OpenID Connect: Authorization Code + PKCE.
class TelegramOidcService implements OidcProviderPort {
  TelegramOidcService(this._env, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.timestamp;

  final Env _env;

  final DateTime Function() _clock;

  static const _issuer = 'https://oauth.telegram.org';

  /// How far ahead of our clock `iat` may be.
  static const _maxClockSkew = Duration(seconds: 60);

  /// A token is issued within the sign-in it answers.
  static const _maxTokenAge = Duration(seconds: kOAuthStateExpiresIn + 60);

  final _idTokenVerifier = OidcIdTokenVerifier(
    jwksUri: Uri.parse('$_issuer/.well-known/jwks.json'),
    allowedIssuers: const {_issuer},
    allowedAlgorithms: const ['RS256', 'ES256'],
  );

  @override
  OidcProviderId get id => OidcProviderId.telegram;

  @override
  bool get isConfigured =>
      _env.telegramLoginClientId.isNotEmpty &&
      _env.telegramLoginClientSecret.isNotEmpty;

  @override
  Uri buildAuthorizeUri({
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required String nonce,
  }) => Uri.parse('$_issuer/auth').replace(
    queryParameters: {
      'client_id': _env.telegramLoginClientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'openid profile',
      'state': state,
      'nonce': nonce,
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
    },
  );

  @override
  Future<OidcIdentity> exchangeCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
    required String expectedNonce,
  }) async {
    if (!isConfigured) {
      throw const OidcProviderDisabledException();
    }
    final credentials = base64Encode(
      utf8.encode(
        '${_env.telegramLoginClientId}:${_env.telegramLoginClientSecret}',
      ),
    );
    final response = await http
        .post(
          Uri.parse('$_issuer/token'),
          headers: {
            'Authorization': 'Basic $credentials',
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: {
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'client_id': _env.telegramLoginClientId,
            'code_verifier': codeVerifier,
          },
        )
        .timeout(
          kOidcProviderCallTimeout,
          onTimeout: () => throw const OidcTokenExchangeFailedException(
            description: 'Telegram token exchange timed out',
          ),
        );
    if (response.statusCode != 200) {
      throw OidcTokenExchangeFailedException(
        description: 'Telegram token exchange failed: ${response.statusCode}',
      );
    }
    return verifyIdToken(
      _idTokenOf(response.body),
      expectedNonce: expectedNonce,
    );
  }

  @override
  Future<OidcIdentity> verifyIdToken(
    String idToken, {
    String? expectedNonce,
  }) async {
    if (_env.telegramLoginClientId.isEmpty) {
      throw const OidcProviderDisabledException();
    }
    final claims = await _idTokenVerifier.verify(
      idToken,
      allowedAudiences: {_env.telegramLoginClientId},
      // Telegram documents `nonce` for its JS library but not for the redirect
      // flow, so a token without one is accepted: state, PKCE and the
      // single-use code protect the flow. A different nonce is still rejected.
      noncePolicy: OidcNoncePolicy.matchWhenPresent,
      expectedNonce: expectedNonce,
    );
    _checkIssuedAt(claims['iat']);
    // `sub` is the identity key; the `id` claim is a different number.
    final sub = claims['sub'];
    if (sub is! String || sub.isEmpty) {
      throw const OidcIdTokenInvalidException();
    }
    final telegramId = claims['id'];
    final username = claims['preferred_username'];
    return OidcIdentity(
      sub: sub,
      name: _displayName(claims['name']),
      publicData: {
        'telegramId': ?telegramId,
        if (AccountCredentialEntity.normalizeDeviceLabel(username) != null)
          AccountCredentialEntity.kDeviceLabelKey:
              AccountCredentialEntity.normalizeDeviceLabel('@$username'),
      },
    );
  }

  /// The `id_token` of a token reply. A body that cannot be read is not
  /// reported as a parse error, whose text would quote the body.
  static String _idTokenOf(String body) {
    Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      throw const OidcIdTokenInvalidException();
    }
    if (json case {'id_token': final String idToken} when idToken.isNotEmpty) {
      return idToken;
    }
    throw const OidcIdTokenInvalidException();
  }

  void _checkIssuedAt(Object? iat) {
    if (iat is! num) {
      throw const OidcIdTokenInvalidException();
    }
    final age = Duration(
      milliseconds: _clock().millisecondsSinceEpoch - (iat * 1000).toInt(),
    );
    if (age < -_maxClockSkew || age > _maxTokenAge) {
      throw const OidcIdTokenInvalidException();
    }
  }

  /// The longest run of whole characters of the trimmed [claim] that fits
  /// [kTitleMaxLength], or [kNewMemberDisplayName] when nothing is left.
  static String _displayName(Object? claim) {
    final name = StringBuffer();
    if (claim is String) {
      for (final character in claim.trim().characters) {
        if (name.length + character.length > kTitleMaxLength) break;
        name.write(character);
      }
    }
    final cut = name.toString().trimRight();
    return cut.isEmpty ? kNewMemberDisplayName : cut;
  }
}
