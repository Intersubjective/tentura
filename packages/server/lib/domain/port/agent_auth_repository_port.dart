import 'dart:typed_data';

import '../entity/agent_auth.dart';
import '../entity/agent_redirect_uris.dart';
import '../entity/user_entity.dart';

typedef AgentTokenLookup = ({
  AgentToken token,
  AgentTokenFamily family,
  AgentGrant grant,
  UserEntity user,
  List<String> effectiveScopes,
});

typedef LockedAgentRefresh = ({
  AgentToken token,
  List<String> effectiveScopes,
  Uint8List? encryptedGraceResponse,
});

abstract interface class AgentAuthRepositoryPort {
  Future<void> createClient(AgentClient client);
  Future<AgentClient?> readClient(String id);
  Future<({String? name, bool verified})?> readClientPresentation(String id);
  Future<AgentRedirectUris?> readRegisteredRedirectUris(String id);

  Future<CimdClient?> readCachedCimdClient(String id, {required DateTime at});
  Future<bool> saveCimdClient(CimdClient client, {required DateTime expiresAt});

  /// Registers a new public client. Returns null when registration is full.
  Future<String?> registerDynamicClient({
    required AgentRedirectUris redirectUris,
    String? clientName,
  });

  Future<void> deleteUnusedDynamicClients({required DateTime unusedSince});

  /// Registers a missing resource with canonical scopes, without changing
  /// scopes already registered for that URI.
  Future<void> ensureResource(Uri uri);
  Future<OAuthResource?> readResource(String uri);

  Future<void> createGrant(AgentConsent consent);
  Future<Map<String, int>> livePreapprovalCounts(String userId);
  Future<List<AgentGrant>> listGrants(String userId, {bool includeRevoked});
  Future<bool> narrowGrant({
    required String userId,
    required String grantId,
    required List<String> scopes,
    required AgentGrantPolicy policy,
    required String version,
  });
  Future<void> recordGrantUse(String grantId, DateTime at);
  Future<bool> revokeGrant({
    required String userId,
    required String grantId,
    required DateTime at,
  });

  Future<void> createFamily(AgentTokenFamily family);
  Future<AgentTokenFamily?> readFamily(String id);
  Future<void> createToken(AgentToken token);
  Future<AgentToken?> readToken(String hash);
  Future<AgentTokenLookup?> lookupByHash(String hash);

  /// Locks the live grant and family until the enclosing exchange commits.
  Future<LockedAgentRefresh?> lockRefresh({
    required String hash,
    required String clientId,
    required String resource,
  });
  Future<void> spendRefresh({
    required String hash,
    required String successorHash,
    required DateTime at,
    required DateTime graceUntil,
    required Uint8List encryptedResponse,
  });
  Future<void> revokeToken({required String hash, required String clientId});

  Future<void> createCode(AgentAuthCode code);
  Future<AgentAuthCode?> readCode(String hash);
  Future<bool> claimCode(String hash);
  Future<void> linkIssuedFamily(String codeHash, String familyId);
  Future<void> revokeIssuedFamily(String codeHash);

  Future<void> createAuthorization(
    OAuthAuthorizeRequest request, {
    DateTime? createdAt,
    OAuthSessionBinding? binding,
  });
  Future<OAuthAuthorizeTransaction?> readAuthorization(String id);
  Future<bool> bindAuthorization(
    String id,
    OAuthSessionBinding binding, {
    bool forProfileSetup = false,
  });

  Future<void> requireAuthorizationProfileSetup(String id, String accountId);

  /// Within the decision transaction, consume only for the matching live
  /// session and CSRF proof, keeping session revocation ordered with the claim.
  Future<bool> consumeAuthorization({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
    required String incompleteDisplayName,
  });

  /// Claim the profile proof once, clearing the prerequisite in the same unit
  /// of work as the account update.
  Future<bool> claimAuthorizationProfileSetup({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
  });

  /// Atomically revoke the live session and clear its matching consent proof
  /// without consuming the authorization request.
  Future<bool> switchAuthorizationAccount({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
  });
}
