import 'sealed_payload.dart';

/// Authenticates cached responses against the hash of the spent credential.
final class OAuthRefreshGrace extends SealedPayload {
  OAuthRefreshGrace(super.secret) : super(purpose: 'oauth-refresh-grace-v1');
}
