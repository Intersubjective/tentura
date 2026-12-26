import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/env.dart';

/// Signed OAuth transaction payload stored in `__Host-tentura_oauth`.
class OAuthStatePayload {
  const OAuthStatePayload({
    required this.provider,
    required this.state,
    required this.codeVerifier,
    required this.nonce,
    required this.returnTo,
    this.inviteId,
    this.linkAccountId,
    this.authAttemptId,
  });

  /// The provider this sign-in was started with. All providers share one
  /// cookie, so a callback must refuse a state issued for another provider.
  final OidcProviderId provider;
  final String state;
  final String codeVerifier;
  final String nonce;
  final String? inviteId;
  final String returnTo;

  /// Present in Settings link mode: the account the verified identity
  /// must strict-link to. When set, the callback links instead of logging in
  /// and mints NO session.
  final String? linkAccountId;

  /// Non-secret funnel correlation id from the landing (optional).
  final String? authAttemptId;
}

/// Signed payload of [kCookieOidcConfirmationName]: a verified identity whose
/// owner has yet to say whether to create a profile for it.
class OidcConfirmationPayload {
  const OidcConfirmationPayload({
    required this.provider,
    required this.identity,
    required this.formToken,
    required this.returnTo,
    this.inviteId,
    this.authAttemptId,
  });

  final OidcProviderId provider;

  /// Carries no email: only a provider that asserts no contact asks.
  final OidcIdentity identity;

  /// The submitted form must repeat this value.
  final String formToken;
  final String returnTo;
  final String? inviteId;
  final String? authAttemptId;
}

@Injectable(order: 3)
class OAuthStateCodec {
  const OAuthStateCodec(this._env);

  static const _confirmationPurpose = 'oidc_confirm';
  static final _confirmationAudience = Audience.one('tentura:oidc_confirm');

  final Env _env;

  String encode(OAuthStatePayload payload) =>
      JWT({
        'provider': payload.provider.slug,
        'state': payload.state,
        'cv': payload.codeVerifier,
        'nonce': payload.nonce,
        if (payload.inviteId != null && payload.inviteId!.isNotEmpty)
          'invite': payload.inviteId,
        if (payload.linkAccountId != null && payload.linkAccountId!.isNotEmpty)
          'lacc': payload.linkAccountId,
        if (payload.authAttemptId != null && payload.authAttemptId!.isNotEmpty)
          'aaid': payload.authAttemptId,
        'returnTo': payload.returnTo,
      }).sign(
        _env.privateKey,
        algorithm: JWTAlgorithm.EdDSA,
        expiresIn: const Duration(seconds: kOAuthStateExpiresIn),
      );

  OAuthStatePayload decode(String token) {
    try {
      final jwt = JWT.verify(token, _env.publicKey);
      final map = jwt.payload as Map<String, dynamic>;
      final provider = OidcProviderId.values
          .where((id) => id.slug == map['provider'])
          .firstOrNull;
      final state = map['state'] as String? ?? '';
      final cv = map['cv'] as String? ?? '';
      final nonce = map['nonce'] as String? ?? '';
      final returnTo = map['returnTo'] as String? ?? '';
      if (provider == null || state.isEmpty || cv.isEmpty || nonce.isEmpty) {
        throw const OidcStateMismatchException();
      }
      return OAuthStatePayload(
        provider: provider,
        state: state,
        codeVerifier: cv,
        nonce: nonce,
        inviteId: map['invite'] as String?,
        linkAccountId: map['lacc'] as String?,
        authAttemptId: map['aaid'] as String?,
        returnTo: returnTo,
      );
    } catch (e) {
      if (e is OidcStateMismatchException) rethrow;
      throw const OidcStateMismatchException();
    }
  }

  String encodeConfirmation(OidcConfirmationPayload payload) =>
      JWT(
        {
          'purpose': _confirmationPurpose,
          'provider': payload.provider.slug,
          'identity': {
            'sub': payload.identity.sub,
            'name': payload.identity.name,
            'publicData': ?payload.identity.publicData,
          },
          'form': payload.formToken,
          'returnTo': payload.returnTo,
          'invite': ?payload.inviteId,
          'aaid': ?payload.authAttemptId,
        },
        issuer: _env.publicOrigin,
        audience: _confirmationAudience,
      ).sign(
        _env.privateKey,
        algorithm: JWTAlgorithm.EdDSA,
        expiresIn: const Duration(seconds: kOidcConfirmationExpiresIn),
      );

  /// The payload of [token], or null when it is not a live confirmation this
  /// server issued.
  OidcConfirmationPayload? decodeConfirmation(String token) {
    try {
      final payload = JWT
          .verify(
            token,
            _env.publicKey,
            issuer: _env.publicOrigin,
            audience: _confirmationAudience,
          )
          .payload;
      if (payload case {
        'purpose': _confirmationPurpose,
        'provider': final String slug,
        'identity':
            {'sub': final String sub, 'name': final String name} &&
            final Map<String, dynamic> identity,
        'form': final String formToken,
        'returnTo': final String returnTo,
      }) {
        return OidcConfirmationPayload(
          provider: OidcProviderId.values.firstWhere((id) => id.slug == slug),
          identity: OidcIdentity(
            sub: sub,
            name: name,
            publicData: identity['publicData'] as Map<String, dynamic>?,
          ),
          formToken: formToken,
          returnTo: returnTo,
          inviteId: payload['invite'] as String?,
          authAttemptId: payload['aaid'] as String?,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
