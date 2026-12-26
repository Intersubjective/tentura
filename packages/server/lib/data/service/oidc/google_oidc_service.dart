import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/util/oidc_claim_util.dart';
import 'package:tentura_server/env.dart';

import 'oidc_id_token_verifier.dart';

@Injectable(as: OidcProviderPort, order: 1)
class GoogleOidcService implements OidcProviderPort {
  GoogleOidcService(this._env);

  final Env _env;

  static const _authorizeHost = 'https://accounts.google.com';
  static const _tokenUrl = 'https://oauth2.googleapis.com/token';
  static const _jwksUrl = 'https://www.googleapis.com/oauth2/v3/certs';

  final _idTokenVerifier = OidcIdTokenVerifier(
    jwksUri: Uri.parse(_jwksUrl),
    allowedIssuers: const {
      'https://accounts.google.com',
      'accounts.google.com',
    },
  );

  @override
  OidcProviderId get id => OidcProviderId.google;

  @override
  bool get isConfigured =>
      _env.googleClientId.isNotEmpty && _env.googleClientSecret.isNotEmpty;

  @override
  Uri buildAuthorizeUri({
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required String nonce,
  }) =>
      Uri.parse('$_authorizeHost/o/oauth2/v2/auth').replace(
        queryParameters: {
          'client_id': _env.googleClientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': 'openid email profile',
          'state': state,
          'nonce': nonce,
          'code_challenge': codeChallenge,
          'code_challenge_method': 'S256',
          'prompt': 'select_account',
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
    final tokenResponse = await http
        .post(
          Uri.parse(_tokenUrl),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'client_id': _env.googleClientId,
            'client_secret': _env.googleClientSecret,
            'code_verifier': codeVerifier,
          },
        )
        .timeout(
          kOidcProviderCallTimeout,
          onTimeout: () => throw const OidcTokenExchangeFailedException(
            description: 'Google token exchange timed out',
          ),
        );
    if (tokenResponse.statusCode != 200) {
      throw OidcTokenExchangeFailedException(
        description: 'Google token exchange failed: ${tokenResponse.statusCode}',
      );
    }
    return _verifyIdToken(
      _idTokenOf(tokenResponse.body),
      expectedNonce: expectedNonce,
    );
  }

  @override
  Future<OidcIdentity> verifyIdToken(
    String idToken, {
    String? expectedNonce,
  }) {
    // Native verify needs only the client id (no secret / web flow config).
    if (_env.googleClientId.isEmpty) {
      throw const OidcProviderDisabledException();
    }
    return _verifyIdToken(idToken, expectedNonce: expectedNonce);
  }

  Future<OidcIdentity> _verifyIdToken(
    String idToken, {
    String? expectedNonce,
  }) async {
    final payload = await _idTokenVerifier.verify(
      idToken,
      // The web/server client (= Android `serverClientId`) and the iOS client
      // id when configured. iOS `google_sign_in` tokens use the iOS client as
      // `aud`, not the web client.
      allowedAudiences: {
        _env.googleClientId,
        if (_env.googleIosClientId.isNotEmpty) _env.googleIosClientId,
      },
      noncePolicy: OidcNoncePolicy.required,
      // Native id tokens carry no server-issued nonce: null skips the check.
      expectedNonce: expectedNonce,
    );
    final sub = payload['sub'] as String? ?? '';
    if (sub.isEmpty) {
      throw const OidcIdTokenInvalidException();
    }
    return OidcIdentity(
      sub: sub,
      email: payload['email'] as String? ?? '',
      name: payload['name'] as String? ?? '',
      emailVerified: parseOidcEmailVerified(payload['email_verified']),
      publicData: {
        if (payload['picture'] != null) 'picture': payload['picture'],
        if (payload['email_verified'] != null)
          'email_verified': payload['email_verified'],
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
}
