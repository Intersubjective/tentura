import 'credential_entity.dart';

/// What `GET /api/v2/accounts/me/credentials` says about the current account.
class SignInMethods {
  const SignInMethods({
    this.credentials = const [],
    this.linkableProviders = const {},
  });

  /// The methods already linked.
  final List<CredentialEntity> credentials;

  /// Credential types the server can link on this deployment.
  final Set<String> linkableProviders;
}
