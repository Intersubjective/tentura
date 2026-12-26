import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';

/// Exchange an OAuth authorization code for a verified OIDC identity.
abstract class OidcProviderPort {
  OidcProviderId get id;

  bool get isConfigured;

  /// Provider URL the browser is sent to for sign-in.
  Uri buildAuthorizeUri({
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required String nonce,
  });

  Future<OidcIdentity> exchangeCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
    required String expectedNonce,
  });

  /// Verify a provider-issued id token directly (native sign-in flow): JWKS
  /// signature, issuer, and an `aud` allow-list of our client ids.
  /// When [expectedNonce] is null the nonce check is skipped (native tokens
  /// carry no server-issued nonce). Requires only the client id (no client
  /// secret), so it works even when the web OAuth flow is unconfigured.
  Future<OidcIdentity> verifyIdToken(
    String idToken, {
    String? expectedNonce,
  });
}
