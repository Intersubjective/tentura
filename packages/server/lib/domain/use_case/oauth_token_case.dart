import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:uuid/uuid.dart';

import '../entity/agent_auth.dart';
import '../port/agent_auth_repository_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import '../util/oauth_refresh_grace.dart';
import '../util/oauth_secret.dart';
import 'agent_resource_registry.dart';

sealed class OAuthTokenExchange {
  const OAuthTokenExchange();
}

enum OAuthTokenFailure implements OAuthTokenExchange {
  invalidGrant,
  invalidTarget,
}

final class OAuthIssuedTokens extends OAuthTokenExchange {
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
  const OAuthTokenCase(
    this._repository,
    this._resources,
    this._unitOfWork,
    this._refreshGrace,
  );

  static const accessLifetime = Duration(hours: 1);
  static const _graceWindow = Duration(seconds: 30);
  static const _refreshLifetime = Duration(days: 30);

  final AgentAuthRepositoryPort _repository;
  final AgentResourceRegistry _resources;
  final MutatingUnitOfWorkPort _unitOfWork;
  final OAuthRefreshGrace _refreshGrace;

  Future<OAuthTokenExchange> exchangeCode({
    required String code,
    required String clientId,
    required String redirectUri,
    required String verifier,
    required Uri resource,
  }) async {
    final audience = await _resources.resolve(resource);
    if (audience == null) return OAuthTokenFailure.invalidTarget;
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
          return OAuthTokenFailure.invalidGrant;
        }

        if (!await _repository.claimCode(hash)) {
          // A concurrent claim waits for the winner's transaction. The family
          // association is committed before the losing request can revoke it.
          await _repository.revokeIssuedFamily(hash);
          return OAuthTokenFailure.invalidGrant;
        }

        final familyId = const Uuid().v4();
        await _repository.createFamily((
          id: familyId,
          grantId: authorization.grantId,
          resource: authorization.resource,
          scopes: authorization.scopes,
        ));
        await _repository.linkIssuedFamily(hash, familyId);

        return _issuePair(familyId, authorization.scopes, DateTime.timestamp());
      },
    );
  }

  Future<OAuthTokenExchange> exchangeRefresh({
    required String refreshToken,
    required String clientId,
    required Uri resource,
    required Set<String>? requestedScopes,
  }) async {
    final audience = await _resources.resolve(resource);
    if (audience == null) return OAuthTokenFailure.invalidTarget;
    final hash = hashOAuthSecret(refreshToken);

    return _unitOfWork.run(
      action: () async {
        final active = await _repository.lockRefresh(
          hash: hash,
          clientId: clientId,
          resource: audience.uri,
        );
        if (active == null) return OAuthTokenFailure.invalidGrant;

        final scopes = active.effectiveScopes;
        if (requestedScopes != null &&
            !const SetEquality<String>().equals(
              requestedScopes,
              scopes.toSet(),
            )) {
          return OAuthTokenFailure.invalidGrant;
        }

        final now = DateTime.timestamp();
        final token = active.token;
        final graceUntil = token.graceUntil;
        final cached = active.encryptedGraceResponse;
        if (token.spentAt != null) {
          if (cached != null &&
              graceUntil != null &&
              now.isBefore(graceUntil)) {
            final response = _refreshGrace.open(hash, cached);
            if (response == null) return OAuthTokenFailure.invalidGrant;
            if (jsonDecode(response)
                case [
                  final String access,
                  final String refresh,
                  ...final returnedScopes,
                ]
                when const ListEquality<Object?>().equals(
                  returnedScopes,
                  scopes,
                )) {
              return OAuthIssuedTokens(
                accessToken: access,
                refreshToken: refresh,
                scopes: scopes,
              );
            }
            return OAuthTokenFailure.invalidGrant;
          }
          await _repository.revokeToken(hash: hash, clientId: clientId);
          return OAuthTokenFailure.invalidGrant;
        }
        if (!now.isBefore(token.expiresAt)) {
          return OAuthTokenFailure.invalidGrant;
        }

        final issued = await _issuePair(token.familyId, scopes, now);
        await _repository.spendRefresh(
          hash: hash,
          successorHash: hashOAuthSecret(issued.refreshToken),
          at: now,
          graceUntil: now.add(_graceWindow),
          encryptedResponse: _refreshGrace.seal(
            hash,
            jsonEncode([issued.accessToken, issued.refreshToken, ...scopes]),
          ),
        );
        return issued;
      },
    );
  }

  Future<OAuthIssuedTokens> _issuePair(
    String familyId,
    List<String> scopes,
    DateTime now,
  ) async {
    final access = newOAuthSecret();
    final refresh = newOAuthSecret();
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
      scopes: scopes,
    );
  }

  Future<void> revoke({required String token, required String clientId}) =>
      _repository.revokeToken(hash: hashOAuthSecret(token), clientId: clientId);
}
