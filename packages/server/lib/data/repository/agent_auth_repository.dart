import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/agent_redirect_uris.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';

import '../database/tentura_db.dart';
import '../mapper/agent_grant_mapper.dart';
import '../mapper/user_mapper.dart';

enum _AuthorizationClaim { decision, switchAccount, profileSetup }

@Singleton(
  as: AgentAuthRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class AgentAuthRepository implements AgentAuthRepositoryPort {
  const AgentAuthRepository(this._db);

  final TenturaDb _db;
  static const _dynamicClientCap = 10000;

  @override
  Future<void> createClient(AgentClient client) async {
    await _db
        .into(_db.agentClients)
        .insert(
          AgentClientsCompanion.insert(
            id: client.id,
            kind: client.kind,
            verified: Value(client.verified),
          ),
        );
  }

  @override
  Future<AgentClient?> readClient(String id) async {
    final row = await (_db.select(
      _db.agentClients,
    )..where((client) => client.id.equals(id))).getSingleOrNull();
    return row == null
        ? null
        : (id: row.id, kind: row.kind, verified: row.verified);
  }

  @override
  Future<({String? name, bool verified})?> readClientPresentation(
    String id,
  ) async {
    final row = await (_db.select(
      _db.agentClients,
    )..where((client) => client.id.equals(id))).getSingleOrNull();
    return row == null ? null : (name: row.clientName, verified: row.verified);
  }

  @override
  Future<AgentRedirectUris?> readRegisteredRedirectUris(String id) async {
    final clients = _db.agentClients;
    final query = _db.selectOnly(clients)
      ..addColumns([clients.redirectUris])
      ..where(clients.id.equals(id) & clients.kind.equals('cimd').not());
    final row = await query.getSingleOrNull();
    return AgentRedirectUris.tryParse(row?.read(clients.redirectUris));
  }

  @override
  Future<CimdClient?> readCachedCimdClient(
    String id, {
    required DateTime at,
  }) async {
    final row =
        await (_db.select(_db.agentClients)..where(
              (client) =>
                  client.id.equals(id) &
                  client.kind.equals('cimd') &
                  client.metadataExpiresAt.isBiggerThanValue(PgDateTime(at)),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    final name = row.clientName;
    final redirectUris = AgentRedirectUris.tryParse(row.redirectUris);
    if (name == null || redirectUris == null) return null;
    final logo = row.logoUri;
    return (
      id: row.id,
      name: name,
      redirectUris: redirectUris,
      logoUri: logo == null ? null : Uri.parse(logo),
      verified: row.verified,
    );
  }

  @override
  Future<bool> saveCimdClient(
    CimdClient client, {
    required DateTime expiresAt,
  }) async {
    final row = AgentClientsCompanion.insert(
      id: client.id,
      kind: 'cimd',
      verified: Value(client.verified),
      clientName: Value(client.name),
      redirectUris: Value(client.redirectUris.values),
      logoUri: Value(client.logoUri?.toString()),
      metadataExpiresAt: Value(PgDateTime(expiresAt)),
    );
    return await _db
            .into(_db.agentClients)
            .insertReturningOrNull(
              row,
              onConflict: DoUpdate.withExcluded(
                (_, fetched) => AgentClientsCompanion.custom(
                  verified: fetched.verified,
                  clientName: fetched.clientName,
                  redirectUris: fetched.redirectUris,
                  logoUri: fetched.logoUri,
                  metadataExpiresAt: fetched.metadataExpiresAt,
                ),
                where: (stored, _) => stored.kind.equals('cimd'),
              ),
            ) !=
        null;
  }

  @override
  Future<String?> registerDynamicClient({
    required AgentRedirectUris redirectUris,
    String? clientName,
  }) => _db.withTransaction(() async {
    // Hold the registry write lock across the count and insert.
    await _db.customStatement(
      'LOCK TABLE public.agent_client IN SHARE ROW EXCLUSIVE MODE',
    );
    final count = await _db.agentClients
        .count(where: (client) => client.kind.equals('dcr'))
        .getSingle();
    if (count >= _dynamicClientCap) return null;

    final id = const Uuid().v4();
    await _db
        .into(_db.agentClients)
        .insert(
          AgentClientsCompanion.insert(
            id: id,
            kind: 'dcr',
            clientName: Value(clientName),
            redirectUris: Value(redirectUris.values),
          ),
        );
    return id;
  });

  @override
  Future<void> deleteUnusedDynamicClients({
    required DateTime unusedSince,
  }) async {
    // Keep clients still referenced by authorizations or grant history.
    await _db.customUpdate(
      r'''
DELETE FROM public.agent_client AS client
WHERE client.kind = 'dcr'
  AND coalesce(client.last_used_at, client.created_at) < $1
  AND NOT EXISTS (SELECT FROM public.agent_grant WHERE client_id = client.id)
  AND NOT EXISTS (SELECT FROM public.agent_auth_code WHERE client_id = client.id)
  AND NOT EXISTS (SELECT FROM public.oauth_authorize_tx WHERE client_id = client.id)
''',
      variables: [
        Variable(PgDateTime(unusedSince), PgTypes.timestampWithTimezone),
      ],
      updates: {_db.agentClients},
      updateKind: UpdateKind.delete,
    );
  }

  @override
  Future<void> ensureResource(Uri uri) async {
    await _db.customUpdate(
      r'''
INSERT INTO public.oauth_resource (uri, scopes)
SELECT $1, scopes FROM public.oauth_resource WHERE uri = 'https://tentura.io/mcp'
ON CONFLICT (uri) DO NOTHING
''',
      variables: [Variable(uri.toString())],
      updates: {_db.oAuthResources},
      updateKind: UpdateKind.insert,
    );
  }

  @override
  Future<OAuthResource?> readResource(String uri) async {
    final row = await (_db.select(
      _db.oAuthResources,
    )..where((resource) => resource.uri.equals(uri))).getSingleOrNull();
    return row == null
        ? null
        : (uri: row.uri, scopes: List<String>.unmodifiable(row.scopes));
  }

  @override
  Future<void> createGrant(AgentConsent consent) async {
    await _db.into(_db.agentGrants).insert(consent.toCompanion());
  }

  @override
  Future<Map<String, int>> livePreapprovalCounts(String userId) async {
    // An operation id alone is attributable only when unique for this owner.
    // New writes persist the grant as well, so callers may reuse operation ids.
    final rows = await _db
        .customSelect(
          r'''
WITH live AS (
  SELECT preapproved_by_grant, preapproved_by_operation
  FROM public.beacon_forward_edge
  WHERE sender_id = $1 AND cancelled_at IS NULL AND preapproved_by_operation IS NOT NULL
    AND preapproval_consumed_at IS NULL AND preapproval_revoked_at IS NULL
  UNION ALL
  SELECT preapproved_by_grant, preapproved_by_operation
  FROM public.phantom_pending_forward
  WHERE sender_id = $1 AND state IN ('pending', 'claimed') AND preapproved_by_operation IS NOT NULL
    AND preapproval_consumed_at IS NULL AND preapproval_revoked_at IS NULL
), attributed AS (
  SELECT coalesce(preapproved_by_grant, (
    SELECT min(g.id::text)::uuid FROM public.agent_operation op
    JOIN public.agent_grant g ON g.id = op.grant_id
    WHERE g.user_id = $1 AND op.tool = 'tentura_request_share'
      AND op.operation_id = live.preapproved_by_operation
    HAVING count(*) = 1
  )) AS grant_id FROM live
)
SELECT grant_id::text AS grant_id, count(*) AS approvals FROM attributed
WHERE grant_id IS NOT NULL GROUP BY grant_id
''',
          variables: [Variable.withString(userId)],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('grant_id'): row.read<int>('approvals'),
    };
  }

  @override
  Future<List<AgentGrant>> listGrants(
    String userId, {
    bool includeRevoked = false,
  }) async {
    final query = _db.select(_db.agentGrants)
      ..where((grant) => grant.userId.equals(userId))
      ..orderBy([(grant) => OrderingTerm.desc(grant.createdAt)]);
    if (!includeRevoked) query.where((grant) => grant.revokedAt.isNull());
    return (await query.get()).map((row) => row.toEntity()).toList();
  }

  @override
  Future<bool> narrowGrant({
    required String userId,
    required String grantId,
    required List<String> scopes,
    required AgentGrantPolicy policy,
    required String version,
  }) async {
    final changed = await _db.customUpdate(
      r'''
UPDATE public.agent_grant
SET scopes = $3, policy = $4, version = gen_random_uuid()
WHERE id = $1 AND user_id = $2 AND revoked_at IS NULL AND $3 <@ scopes
  AND version::text = $5
''',
      variables: [
        Variable(UuidValue.fromString(grantId), PgTypes.uuid),
        Variable(userId),
        Variable(scopes, PgTypes.textArray),
        Variable(agentGrantPolicyJson(policy), PgTypes.jsonb),
        Variable(version),
      ],
      updates: {_db.agentGrants},
    );
    return changed == 1;
  }

  @override
  Future<void> recordGrantUse(String grantId, DateTime at) async {
    final usedAt = PgDateTime(at);
    final update = _db.update(_db.agentGrants)
      ..where(
        (grant) =>
            grant.id.equals(UuidValue.fromString(grantId)) &
            grant.revokedAt.isNull() &
            (grant.lastUsedAt.isNull() |
                grant.lastUsedAt.isSmallerThanValue(usedAt)),
      );
    await update.write(AgentGrantsCompanion(lastUsedAt: Value(usedAt)));
  }

  @override
  Future<bool> revokeGrant({
    required String userId,
    required String grantId,
    required DateTime at,
  }) => _db.withMutatingUser(userId, () async {
    final id = UuidValue.fromString(grantId);
    final matched = await _db.customUpdate(
      r'''
UPDATE public.agent_grant
SET revoked_at = COALESCE(revoked_at, $3)
WHERE id = $1 AND user_id = $2
''',
      variables: [
        Variable(id, PgTypes.uuid),
        Variable(userId),
        Variable(PgDateTime(at), PgTypes.timestampWithTimezone),
      ],
      updates: {_db.agentGrants},
    );
    if (matched == 0) return false;

    // Take a fresh statement snapshot after locking the grant so any family
    // created by a code exchange that already held the grant lock is visible.
    await _db.customUpdate(
      r'''
UPDATE public.agent_token_family AS family
SET revoked_at = grant_row.revoked_at
FROM public.agent_grant AS grant_row
WHERE grant_row.id = $1 AND family.grant_id = grant_row.id
  AND family.revoked_at IS NULL
''',
      variables: [Variable(id, PgTypes.uuid)],
      updates: {_db.agentTokenFamilies},
    );
    return true;
  });

  @override
  Future<void> createFamily(AgentTokenFamily family) async {
    await _db
        .into(_db.agentTokenFamilies)
        .insert(
          AgentTokenFamiliesCompanion.insert(
            id: Value(UuidValue.fromString(family.id)),
            grantId: UuidValue.fromString(family.grantId),
            resource: family.resource,
            scopes: List.of(family.scopes),
          ),
        );
  }

  @override
  Future<AgentTokenFamily?> readFamily(String id) async {
    final row =
        await (_db.select(_db.agentTokenFamilies)
              ..where((family) => family.id.equals(UuidValue.fromString(id))))
            .getSingleOrNull();
    return row == null ? null : _family(row);
  }

  @override
  Future<void> createToken(AgentToken token) async {
    await _db
        .into(_db.agentTokens)
        .insert(
          AgentTokensCompanion.insert(
            tokenHash: token.hash,
            familyId: UuidValue.fromString(token.familyId),
            kind: token.kind,
            expiresAt: PgDateTime(token.expiresAt),
            rotatedTo: Value(token.rotatedTo),
            graceUntil: Value(_pgDate(token.graceUntil)),
            spentAt: Value(_pgDate(token.spentAt)),
          ),
        );
  }

  @override
  Future<AgentToken?> readToken(String hash) async {
    final row = await (_db.select(
      _db.agentTokens,
    )..where((token) => token.tokenHash.equals(hash))).getSingleOrNull();
    return row == null ? null : _token(row);
  }

  @override
  Future<AgentTokenLookup?> lookupByHash(String hash) async {
    final tokens = _db.agentTokens;
    final families = _db.agentTokenFamilies;
    final grants = _db.agentGrants;
    final users = _db.users;
    final query =
        _db.select(tokens).join([
          innerJoin(families, families.id.equalsExp(tokens.familyId)),
          innerJoin(grants, grants.id.equalsExp(families.grantId)),
          innerJoin(users, users.id.equalsExp(grants.userId)),
        ])..where(
          tokens.tokenHash.equals(hash) &
              tokens.kind.equalsValue(AgentTokenKind.access) &
              tokens.expiresAt.isBiggerThan(
                const CustomExpression<PgDateTime>('clock_timestamp()'),
              ) &
              families.revokedAt.isNull() &
              grants.revokedAt.isNull(),
        );
    final row = await query.getSingleOrNull();
    if (row == null) return null;
    final family = _family(row.readTable(families));
    final grant = row.readTable(grants).toEntity();
    return (
      token: _token(row.readTable(tokens)),
      family: family,
      grant: grant,
      user: userModelToEntity(row.readTable(users)),
      effectiveScopes: _effectiveScopes(family.scopes, grant.consent.scopes),
    );
  }

  @override
  Future<LockedAgentRefresh?> lockRefresh({
    required String hash,
    required String clientId,
    required String resource,
  }) async {
    // Grant writes lock the grant first. Serialize exchanges and token
    // revocations on the family before reading the current token state.
    final grant = await _db
        .customSelect(
          r'''
SELECT g.scopes
FROM public.agent_grant AS g
JOIN public.agent_token_family AS f ON f.grant_id = g.id
JOIN public.agent_token AS t ON t.family_id = f.id
WHERE t.token_hash = $1 AND t.kind = 'refresh'
  AND g.client_id = $2 AND f.resource = $3 AND g.revoked_at IS NULL
FOR SHARE OF g
''',
          variables: [Variable(hash), Variable(clientId), Variable(resource)],
        )
        .getSingleOrNull();
    if (grant == null) return null;

    final family = await _db
        .customSelect(
          r'''
SELECT f.scopes
FROM public.agent_token_family AS f
JOIN public.agent_token AS t ON t.family_id = f.id
WHERE t.token_hash = $1 AND f.revoked_at IS NULL
FOR UPDATE OF f
''',
          variables: [Variable(hash)],
        )
        .getSingleOrNull();
    if (family == null) return null;

    final row = await (_db.select(
      _db.agentTokens,
    )..where((token) => token.tokenHash.equals(hash))).getSingleOrNull();
    if (row == null) return null;
    return (
      token: _token(row),
      effectiveScopes: _effectiveScopes(
        family.readWithType(PgTypes.textArray, 'scopes'),
        grant.readWithType(PgTypes.textArray, 'scopes'),
      ),
      encryptedGraceResponse: row.encryptedGraceResponse,
    );
  }

  @override
  Future<void> spendRefresh({
    required String hash,
    required String successorHash,
    required DateTime at,
    required DateTime graceUntil,
    required Uint8List encryptedResponse,
  }) async {
    final tokens = _db.agentTokens;
    await (_db.update(tokens)..where((token) => token.rotatedTo.equals(hash)))
        .write(const AgentTokensCompanion(encryptedGraceResponse: Value(null)));
    await (_db.update(
      tokens,
    )..where((token) => token.tokenHash.equals(hash))).write(
      AgentTokensCompanion(
        rotatedTo: Value(successorHash),
        spentAt: Value(PgDateTime(at)),
        graceUntil: Value(PgDateTime(graceUntil)),
        encryptedGraceResponse: Value(encryptedResponse),
      ),
    );
  }

  @override
  Future<void> revokeToken({
    required String hash,
    required String clientId,
  }) async {
    await _db.customUpdate(
      r'''
WITH owned_token AS (
  SELECT token.token_hash, token.kind, token.family_id
  FROM public.agent_token AS token
  JOIN public.agent_token_family AS family ON family.id = token.family_id
  JOIN public.agent_grant AS grant_row ON grant_row.id = family.grant_id
  WHERE token.token_hash = $1 AND grant_row.client_id = $2
), revoked_family AS (
  UPDATE public.agent_token_family AS family
  SET revoked_at = clock_timestamp()
  FROM owned_token
  WHERE family.id = owned_token.family_id AND owned_token.kind = 'refresh'
    AND family.revoked_at IS NULL
  RETURNING owned_token.token_hash
), cleared_grace AS (
  UPDATE public.agent_token AS token
  SET encrypted_grace_response = NULL
  FROM revoked_family
  WHERE token.token_hash = revoked_family.token_hash
)
DELETE FROM public.agent_token AS token
USING owned_token
WHERE token.token_hash = owned_token.token_hash AND owned_token.kind = 'access'
''',
      variables: [Variable(hash), Variable(clientId)],
      updates: {_db.agentTokenFamilies, _db.agentTokens},
    );
  }

  @override
  Future<void> createCode(AgentAuthCode code) async {
    await _db
        .into(_db.agentAuthCodes)
        .insert(
          AgentAuthCodesCompanion.insert(
            codeHash: code.hash,
            grantId: UuidValue.fromString(code.grantId),
            clientId: code.clientId,
            redirectUri: code.redirectUri,
            codeChallenge: code.codeChallenge,
            resource: code.resource,
            scopes: List.of(code.scopes),
            expiresAt: PgDateTime(code.expiresAt),
            usedAt: Value(_pgDate(code.usedAt)),
          ),
        );
  }

  @override
  Future<AgentAuthCode?> readCode(String hash) async {
    final row = await (_db.select(
      _db.agentAuthCodes,
    )..where((code) => code.codeHash.equals(hash))).getSingleOrNull();
    if (row == null) return null;
    return (
      hash: row.codeHash,
      grantId: row.grantId.uuid,
      clientId: row.clientId,
      redirectUri: row.redirectUri,
      codeChallenge: row.codeChallenge,
      resource: row.resource,
      scopes: List<String>.unmodifiable(row.scopes),
      expiresAt: row.expiresAt.dateTime,
      usedAt: row.usedAt?.dateTime,
    );
  }

  @override
  Future<bool> claimCode(String hash) async {
    final claimed = await _db.customUpdate(
      r'''
WITH live_grant AS (
  SELECT grant_row.id
  FROM public.agent_grant AS grant_row
  JOIN public.agent_auth_code AS code ON code.grant_id = grant_row.id
  WHERE code.code_hash = $1 AND grant_row.revoked_at IS NULL
  FOR SHARE OF grant_row
)
UPDATE public.agent_auth_code AS code
SET used_at = clock_timestamp()
FROM live_grant AS grant_row
WHERE code.code_hash = $1 AND code.used_at IS NULL
  AND code.expires_at > clock_timestamp()
  AND grant_row.id = code.grant_id
''',
      variables: [Variable(hash)],
      updates: {_db.agentAuthCodes},
    );
    return claimed == 1;
  }

  @override
  Future<void> linkIssuedFamily(String codeHash, String familyId) async {
    await (_db.update(
      _db.agentAuthCodes,
    )..where((code) => code.codeHash.equals(codeHash))).write(
      AgentAuthCodesCompanion(
        issuedFamilyId: Value(UuidValue.fromString(familyId)),
      ),
    );
  }

  @override
  Future<void> revokeIssuedFamily(String codeHash) async {
    await _db.customUpdate(
      r'''
UPDATE public.agent_token_family AS family
SET revoked_at = clock_timestamp()
FROM public.agent_auth_code AS code
WHERE code.code_hash = $1 AND family.id = code.issued_family_id
  AND family.revoked_at IS NULL
''',
      variables: [Variable(codeHash)],
      updates: {_db.agentTokenFamilies},
    );
  }

  @override
  Future<void> createAuthorization(
    OAuthAuthorizeRequest request, {
    DateTime? createdAt,
    OAuthSessionBinding? binding,
  }) async {
    await _db
        .into(_db.oAuthAuthorizeTransactions)
        .insert(
          OAuthAuthorizeTransactionsCompanion.insert(
            id: Value(UuidValue.fromString(request.id)),
            clientId: request.clientId,
            redirectUri: request.redirectUri,
            state: request.state,
            codeChallenge: request.codeChallenge,
            resource: request.resource,
            scopes: List.of(request.scopes),
            createdAt: Value.absentIfNull(_pgDate(createdAt)),
            expiresAt: PgDateTime(request.expiresAt),
            sessionId: Value(binding?.sessionId),
            userId: Value(binding?.userId),
            csrfHash: Value(binding?.csrfHash),
          ),
        );
  }

  @override
  Future<OAuthAuthorizeTransaction?> readAuthorization(String id) async {
    final row = await (_db.select(
      _db.oAuthAuthorizeTransactions,
    )..where((tx) => tx.id.equals(UuidValue.fromString(id)))).getSingleOrNull();
    if (row == null) return null;
    return (
      request: (
        id: row.id.uuid,
        clientId: row.clientId,
        redirectUri: row.redirectUri,
        state: row.state,
        codeChallenge: row.codeChallenge,
        resource: row.resource,
        scopes: List<String>.unmodifiable(row.scopes),
        expiresAt: row.expiresAt.dateTime,
      ),
      createdAt: row.createdAt.dateTime,
      profileSetupUserId: row.profileSetupUserId,
      binding: switch ((row.sessionId, row.userId, row.csrfHash)) {
        (final String sessionId, final String userId, final String csrfHash) =>
          (sessionId: sessionId, userId: userId, csrfHash: csrfHash),
        (null, null, null) => null,
        _ => throw StateError('Incomplete OAuth session binding'),
      },
    );
  }

  @override
  Future<void> requireAuthorizationProfileSetup(
    String id,
    String accountId,
  ) async {
    await _db.customUpdate(
      r'''
UPDATE public.oauth_authorize_tx
SET profile_setup_user_id = $2
WHERE id = $1 AND expires_at > clock_timestamp()
  AND (user_id IS NULL OR user_id = $2)
  AND (profile_setup_user_id IS NULL OR profile_setup_user_id = $2)
''',
      variables: [
        Variable(UuidValue.fromString(id), PgTypes.uuid),
        Variable(accountId),
      ],
      updates: {_db.oAuthAuthorizeTransactions},
      updateKind: UpdateKind.update,
    );
  }

  @override
  Future<bool> bindAuthorization(
    String id,
    OAuthSessionBinding binding, {
    bool forProfileSetup = false,
  }) async {
    // Take the session lock before updating the transaction, as decisions do.
    final updated = await _db.customUpdate(
      r'''
WITH live_session AS (
  SELECT id, account_id, expires_at
  FROM public.account_session
  WHERE id = $2 AND account_id = $3 AND revoked_at IS NULL
  FOR SHARE
)
UPDATE public.oauth_authorize_tx AS tx
SET session_id = session.id, user_id = session.account_id, csrf_hash = $4
FROM live_session AS session
WHERE tx.id = $1 AND tx.expires_at > clock_timestamp()
  AND session.expires_at > clock_timestamp()
  AND ($5 OR tx.profile_setup_user_id IS DISTINCT FROM session.account_id)
  AND (tx.session_id IS NULL OR
       (tx.session_id = session.id AND tx.user_id = session.account_id))
''',
      variables: [
        Variable(UuidValue.fromString(id), PgTypes.uuid),
        Variable(binding.sessionId),
        Variable(binding.userId),
        Variable(binding.csrfHash),
        Variable(forProfileSetup),
      ],
      updates: {_db.oAuthAuthorizeTransactions},
      updateKind: UpdateKind.update,
    );
    return updated == 1;
  }

  @override
  Future<bool> consumeAuthorization({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
    required String incompleteDisplayName,
  }) => _claimAuthorization(
    id: id,
    sessionTokenHash: sessionTokenHash,
    csrfHash: csrfHash,
    claim: _AuthorizationClaim.decision,
    incompleteDisplayName: incompleteDisplayName,
  );

  @override
  Future<bool> claimAuthorizationProfileSetup({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
  }) => _claimAuthorization(
    id: id,
    sessionTokenHash: sessionTokenHash,
    csrfHash: csrfHash,
    claim: _AuthorizationClaim.profileSetup,
  );

  @override
  Future<bool> switchAuthorizationAccount({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
  }) => _claimAuthorization(
    id: id,
    sessionTokenHash: sessionTokenHash,
    csrfHash: csrfHash,
    claim: _AuthorizationClaim.switchAccount,
  );

  Future<bool> _claimAuthorization({
    required String id,
    required String sessionTokenHash,
    required String csrfHash,
    required _AuthorizationClaim claim,
    String? incompleteDisplayName,
  }) async {
    // Lock the session first. Profile writes and account switches take the
    // exclusive lock before touching the transaction or user.
    final mutation = switch (claim) {
      _AuthorizationClaim.switchAccount =>
        '''
, cleared AS (
UPDATE public.oauth_authorize_tx AS tx
SET session_id = NULL, user_id = NULL, csrf_hash = NULL,
    profile_setup_user_id = NULL
FROM live_session AS session''',
      _AuthorizationClaim.profileSetup =>
        '''
UPDATE public.oauth_authorize_tx AS tx
SET profile_setup_user_id = NULL,
    csrf_hash = encode(sha256(convert_to(tx.csrf_hash || ':used', 'UTF8')), 'hex')
FROM live_session AS session''',
      _AuthorizationClaim.decision =>
        '''
DELETE FROM public.oauth_authorize_tx AS tx
USING live_session AS session''',
    };
    const profileComplete = r'''
  AND tx.profile_setup_user_id IS DISTINCT FROM session.account_id
  AND EXISTS (
    SELECT 1 FROM public."user" AS account
    WHERE account.id = session.account_id AND account.display_name <> $4
    FOR SHARE
  )
''';
    const revokeClearedSession = '''
RETURNING session.id
)
UPDATE public.account_session AS session
SET revoked_at = clock_timestamp()
FROM cleared
WHERE session.id = cleared.id
''';
    final changed = await _db.customUpdate(
      '''
WITH live_session AS (
  SELECT id, account_id, expires_at
  FROM public.account_session
  WHERE token_hash = \$2 AND revoked_at IS NULL
  FOR ${claim == _AuthorizationClaim.decision ? 'SHARE' : 'UPDATE'}
)
$mutation
'''
      r'''
WHERE tx.id = $1 AND tx.csrf_hash = $3
  AND tx.session_id = session.id AND tx.user_id = session.account_id
  AND tx.expires_at > clock_timestamp()
  AND session.expires_at > clock_timestamp()
'''
      '${claim == _AuthorizationClaim.decision ? profileComplete : ''}'
      '${claim == _AuthorizationClaim.switchAccount ? revokeClearedSession : ''}',
      variables: [
        Variable(UuidValue.fromString(id), PgTypes.uuid),
        Variable(sessionTokenHash),
        Variable(csrfHash),
        if (incompleteDisplayName != null) Variable(incompleteDisplayName),
      ],
      updates: {
        _db.oAuthAuthorizeTransactions,
        if (claim == _AuthorizationClaim.switchAccount) _db.accountSessions,
      },
      updateKind: claim == _AuthorizationClaim.decision
          ? UpdateKind.delete
          : UpdateKind.update,
    );
    return changed == 1;
  }
}

PgDateTime? _pgDate(DateTime? date) => date == null ? null : PgDateTime(date);

List<String> _effectiveScopes(
  List<String> familyScopes,
  List<String> grantScopes,
) {
  final allowed = grantScopes.toSet();
  return List<String>.unmodifiable(familyScopes.where(allowed.contains));
}

AgentTokenFamily _family(AgentTokenFamilyRow row) => (
  id: row.id.uuid,
  grantId: row.grantId.uuid,
  resource: row.resource,
  scopes: List<String>.unmodifiable(row.scopes),
);

AgentToken _token(AgentTokenRow row) => (
  hash: row.tokenHash,
  familyId: row.familyId.uuid,
  kind: row.kind,
  expiresAt: row.expiresAt.dateTime,
  rotatedTo: row.rotatedTo,
  graceUntil: row.graceUntil?.dateTime,
  spentAt: row.spentAt?.dateTime,
);
