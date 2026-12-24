import '../entity/agent_auth.dart';
import '../entity/user_entity.dart';
import '../port/agent_auth_repository_port.dart';
import '../util/oauth_secret.dart';

typedef AuthenticatedAgent = _AuthenticatedAgent<AgentPrincipal>;
typedef AuthenticatedBearerAgent = _AuthenticatedAgent<AgentBearerPrincipal>;

typedef _AuthenticatedAgent<P extends AgentPrincipal> = ({
  P principal,
  AgentGrant grant,
  UserEntity user,
});

final class AgentBearerCase {
  const AgentBearerCase(this._repository);

  final AgentAuthRepositoryPort _repository;

  Future<AgentBearerPrincipal?> resolve(
    String token,
    OAuthResource resource,
  ) async => (await authenticate(token, resource))?.principal;

  Future<AuthenticatedBearerAgent?> authenticate(
    String token,
    OAuthResource resource,
  ) async {
    final active = await _repository.lookupByHash(hashOAuthSecret(token));
    if (active == null || active.family.resource != resource.uri) return null;

    final consent = active.grant.consent;
    return (
      user: active.user,
      grant: active.grant,
      principal: (
        userId: active.user.id,
        grantId: consent.id,
        familyId: active.family.id,
        clientId: consent.clientId,
        effectiveScopes: active.effectiveScopes,
        policy: consent.policy,
      ),
    );
  }

  Future<void> recordUse(AgentPrincipal principal, DateTime at) =>
      _repository.recordGrantUse(principal.grantId, at);
}
