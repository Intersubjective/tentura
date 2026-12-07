import '../entity/agent_auth.dart';
import '../port/agent_auth_repository_port.dart';
import '../util/oauth_secret.dart';

final class AgentBearerCase {
  const AgentBearerCase(this._repository);

  final AgentAuthRepositoryPort _repository;

  Future<AgentPrincipal?> resolve(String token, OAuthResource resource) async {
    final active = await _repository.lookupByHash(hashOAuthSecret(token));
    if (active == null || active.family.resource != resource.uri) return null;

    final consent = active.grant.consent;
    return (
      userId: active.user.id,
      grantId: consent.id,
      familyId: active.family.id,
      clientId: consent.clientId,
      effectiveScopes: active.effectiveScopes,
      policy: consent.policy,
    );
  }

  Future<void> recordUse(AgentPrincipal principal, DateTime at) =>
      _repository.recordGrantUse(principal.grantId, at);
}
