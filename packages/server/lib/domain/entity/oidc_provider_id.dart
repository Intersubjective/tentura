import 'account_credential_entity.dart';

/// An OIDC identity provider users can sign in with.
enum OidcProviderId {
  google('google', CredentialType.oidcGoogle),
  telegram('telegram', CredentialType.oidcTelegram);

  const OidcProviderId(this.slug, this.credentialType);

  /// Name used in URLs, as in `/api/auth/<slug>/start`.
  final String slug;

  /// Type of the credential a sign-in with this provider is stored as.
  final CredentialType credentialType;
}
