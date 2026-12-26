import 'account_credential_entity.dart';

/// An OIDC identity provider users can sign in with.
enum OidcProviderId {
  google('google', 'Google', CredentialType.oidcGoogle),
  telegram('telegram', 'Telegram', CredentialType.oidcTelegram);

  const OidcProviderId(this.slug, this.label, this.credentialType);

  /// Name used in URLs, as in `/api/auth/<slug>/start`.
  final String slug;

  /// Name used in messages and logs.
  final String label;

  /// Type of the credential a sign-in with this provider is stored as.
  final CredentialType credentialType;
}
