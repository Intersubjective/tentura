import 'package:uuid/uuid.dart';

import '../entity/agent_auth.dart';
import '../port/agent_auth_repository_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import '../util/oauth_secret.dart';
import 'agent_resource_registry.dart';

sealed class OAuthCodeExchange {
  const OAuthCodeExchange();
}

enum OAuthCodeFailure implements OAuthCodeExchange {
  invalidGrant,
  invalidTarget,
}

final class OAuthIssuedTokens extends OAuthCodeExchange {
  const OAuthIssuedTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.scopes,
  });

  final String accessToken;
  final String refreshToken;
  final List<String> scopes;
}

final class OAuthTokenCase {
  const OAuthTokenCase(this._repository, this._resources, this._unitOfWork);

  static const accessLifetime = Duration(hours: 1);
  static const _refreshLifetime = Duration(days: 30);

  final AgentAuthRepositoryPort _repository;
  final AgentResourceRegistry _resources;
  final MutatingUnitOfWorkPort _unitOfWork;

  Future<OAuthCodeExchange> exchangeCode({
    required String code,
    required String clientId,
    required String redirectUri,
    required String verifier,
    required Uri resource,
  }) async {
    final audience = await _resources.resolve(resource);
    if (audience == null) return OAuthCodeFailure.invalidTarget;
    final hash = hashOAuthSecret(code);
    final challenge = oauthPkceChallenge(verifier);

    return _unitOfWork.run(
      action: () async {
        final authorization = await _repository.readCode(hash);
        if (authorization == null ||
            authorization.clientId != clientId ||
            authorization.redirectUri != redirectUri ||
            authorization.resource != audience.uri ||
            authorization.codeChallenge != challenge) {
          return OAuthCodeFailure.invalidGrant;
        }

        if (!await _repository.claimCode(hash)) {
          // A concurrent claim waits for the winner's transaction. The family
          // association is committed before the losing request can revoke it.
          await _repository.revokeIssuedFamily(hash);
          return OAuthCodeFailure.invalidGrant;
        }

        final familyId = const Uuid().v4();
        await _repository.createFamily((
          id: familyId,
          grantId: authorization.grantId,
          resource: authorization.resource,
          scopes: authorization.scopes,
        ));
        await _repository.linkIssuedFamily(hash, familyId);

        final access = newOAuthSecret();
        final refresh = newOAuthSecret();
        final now = DateTime.timestamp();
        for (final (token, kind, lifetime) in [
          (access, AgentTokenKind.access, accessLifetime),
          (refresh, AgentTokenKind.refresh, _refreshLifetime),
        ]) {
          await _repository.createToken((
            hash: hashOAuthSecret(token),
            familyId: familyId,
            kind: kind,
            expiresAt: now.add(lifetime),
            rotatedTo: null,
            graceUntil: null,
            spentAt: null,
          ));
        }
        return OAuthIssuedTokens(
          accessToken: access,
          refreshToken: refresh,
          scopes: authorization.scopes,
        );
      },
    );
  }

  Future<void> revoke({required String token, required String clientId}) =>
      _repository.revokeToken(hash: hashOAuthSecret(token), clientId: clientId);
}
