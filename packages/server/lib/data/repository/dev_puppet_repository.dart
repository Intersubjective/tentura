import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/env.dart';

import '../database/tentura_db.dart';
import '../mapper/agent_grant_mapper.dart';

@Singleton(
  as: DevPuppetRepositoryPort<DatabaseConnectionUser>,
  env: [Environment.dev],
)
final class DevPuppetRepository
    implements DevPuppetRepositoryPort<DatabaseConnectionUser> {
  const DevPuppetRepository(this._db, this._env);

  final TenturaDb _db;
  final Env _env;

  static const _clientId = 'qa-dev-operator';
  // The migration seeds the canonical resource even on dev installations
  // that have not registered an OAuth audience for their own host.
  static const _canonicalResource = 'https://tentura.io/mcp';

  @override
  Future<void> lockCreation() {
    final tx = _db.resolvedEngine;
    if (tx.executor is! TransactionExecutor) {
      throw StateError('Dev puppet creation requires an open transaction');
    }
    return tx.customStatement(
      "SELECT pg_advisory_xact_lock(hashtextextended('tentura.dev_puppet.create.v1', 0))",
    );
  }

  @override
  Future<int> countCreatedToday() async {
    final row = await _db.customSelect('''
SELECT created FROM public.dev_puppet_creation_day
WHERE utc_day = (now() AT TIME ZONE 'UTC')::date
''').getSingleOrNull();
    return row?.read<int>('created') ?? 0;
  }

  @override
  Future<DevPuppetAccount?> findByKey({
    required String runId,
    required String key,
  }) => _db
      .customSelect(
        r'SELECT user_id, run_id, key FROM public.dev_puppet WHERE run_id = $1 AND key = $2',
        variables: [Variable(runId), Variable(key)],
      )
      .map(_puppetFromRow)
      .getSingleOrNull();

  @override
  Future<String?> findEmailByUserId(String userId) async {
    final rows = await _db
        .customSelect(
          r'''
SELECT p.run_id, p.key, c.identifier
FROM public.dev_puppet p
JOIN public.account_credential c ON c.account_id = p.user_id
WHERE p.user_id = $1 AND c.type = 'email_otp'
''',
          variables: [Variable(userId)],
        )
        .get();
    if (rows.isEmpty) return null;
    final runId = rows.first.read<String>('run_id');
    final key = rows.first.read<String>('key');
    final addresses = rows.map((row) => row.read<String>('identifier')).toSet();
    final current = devPuppetEmail(runId, key);
    if (addresses.contains(current)) return current;
    // Existing puppets retain their original email credentials. Only read an
    // old address if this puppet owns it, since those addresses could collide.
    final legacy = 'dev-$runId-$key@test.tentura.local';
    return addresses.contains(legacy) ? legacy : null;
  }

  @override
  Future<bool> isPuppet(String userId) async =>
      (await _db
          .customSelect(
            r'SELECT 1 FROM public.dev_puppet WHERE user_id = $1',
            variables: [Variable(userId)],
          )
          .getSingleOrNull()) !=
      null;

  @override
  Future<bool> storeLoginLink({
    required String userId,
    required String tokenHash,
    required Duration lifetime,
  }) async {
    final rows = await _db.customWriteReturning(
      r'''
WITH account AS MATERIALIZED (
  SELECT id FROM public."user" WHERE id = $1 FOR KEY SHARE
)
INSERT INTO public.dev_login_link (user_id, token_hash, expires_at)
SELECT p.user_id, $2, now() + $3::integer * interval '1 second'
FROM account JOIN public.dev_puppet AS p ON p.user_id = account.id
FOR KEY SHARE OF p
RETURNING user_id
''',
      variables: [
        Variable(userId),
        Variable(tokenHash),
        Variable(lifetime.inSeconds),
      ],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<String?> claimLoginLink(String tokenHash) async {
    // Lock the account before its link, matching an account deletion's order.
    // The UPDATE itself arbitrates concurrent claims, not the CTE's snapshot.
    final rows = await _db.customWriteReturning(
      r'''
WITH account AS MATERIALIZED (
  SELECT u.id
  FROM public.dev_login_link AS link
  JOIN public."user" AS u ON u.id = link.user_id
  WHERE link.token_hash = $1 AND link.used_at IS NULL AND link.expires_at > now()
  FOR KEY SHARE OF u
)
UPDATE public.dev_login_link AS link SET used_at = now()
FROM account
WHERE link.token_hash = $1 AND link.used_at IS NULL AND link.expires_at > now()
  AND link.user_id = account.id
RETURNING link.user_id
''',
      variables: [Variable(tokenHash)],
    );
    return rows.singleOrNull?.read<String>('user_id');
  }

  @override
  Future<bool> lockLoginPuppet(String userId) async =>
      await _db
          .customSelect(
            r'SELECT 1 FROM public.dev_puppet WHERE user_id = $1 FOR KEY SHARE',
            variables: [Variable(userId)],
          )
          .getSingleOrNull() !=
      null;

  @override
  Future<void> register(DevPuppetAccount puppet) => createGrantAndPuppet(
    _db.resolvedEngine,
    userId: puppet.userId,
    runId: puppet.runId,
    key: puppet.key,
  );

  @override
  Future<List<DevPuppetAccount>> list({String? runId}) => _db
      .customSelect(
        'SELECT user_id, run_id, key FROM public.dev_puppet '
        '${runId == null ? '' : r'WHERE run_id = $1 '}'
        'ORDER BY run_id, key',
        variables: [if (runId != null) Variable(runId)],
      )
      .map(_puppetFromRow)
      .get();

  static DevPuppetAccount _puppetFromRow(QueryRow row) => (
    userId: row.read<String>('user_id'),
    runId: row.read<String>('run_id'),
    key: row.read<String>('key'),
  );

  @override
  Future<void> createGrantAndPuppet(
    DatabaseConnectionUser tx, {
    required String userId,
    required String runId,
    required String key,
  }) async {
    if (tx.executor is! TransactionExecutor) {
      throw ArgumentError('Dev puppet creation requires an open transaction');
    }
    final localResource = Uri.parse(_env.serverUri.origin).resolve('/mcp');
    final uri = localResource.toString();
    final resourceQuery = tx.select(_db.oAuthResources)
      ..where((row) => row.uri.isIn([uri, _canonicalResource]))
      ..orderBy([(row) => OrderingTerm.desc(row.uri.equals(uri))])
      ..limit(1);
    final resource = await resourceQuery.getSingle();
    final AgentConsent grant = (
      id: const Uuid().v4(),
      userId: userId,
      clientId: _clientId,
      resource: resource.uri,
      scopes: resource.scopes,
      label: 'QA dev operator',
      termsVersion: _env.agentTermsVersion,
      policy: (
        confirmMode: AgentConfirmMode.none,
        admissionMode: AgentAdmissionMode.any,
        dailyOutwardBudget: null,
      ),
    );
    await tx.into(_db.agentGrants).insert(grant.toCompanion());
    await tx.customStatement(
      r'''
INSERT INTO public.dev_puppet (user_id, grant_id, run_id, key)
VALUES ($1, $2::text::uuid, $3, $4)
''',
      [userId, grant.id, runId, key],
    );
  }

  @override
  Future<AgentPrincipal> resolvePrincipal(String userId) async =>
      (await resolvePrincipalWithGrant(userId)).principal;

  @override
  Future<({AgentPrincipal principal, AgentGrant grant})>
  resolvePrincipalWithGrant(
    String userId,
  ) async {
    final grants = _db.agentGrants;
    final grant = await _db
        .customSelect(
          r'''
SELECT g.* FROM public.dev_puppet AS p
JOIN public.agent_grant AS g ON g.id = p.grant_id AND g.user_id = p.user_id
WHERE p.user_id = $1 AND g.client_id = $2
''',
          variables: [Variable(userId), const Variable(_clientId)],
          readsFrom: {grants},
        )
        .map((row) => grants.map(row.data).toEntity())
        .getSingleOrNull();
    if (grant == null) {
      throw const DevPuppetPrincipalRefused(DevPuppetRefusalKind.notPuppet);
    }
    if (grant.revokedAt != null) {
      throw const DevPuppetPrincipalRefused(
        DevPuppetRefusalKind.devGrantRevoked,
      );
    }
    final consent = grant.consent;
    return (
      grant: grant,
      principal: (
        userId: consent.userId,
        grantId: consent.id,
        familyId: null,
        clientId: consent.clientId,
        effectiveScopes: consent.scopes,
        policy: consent.policy,
      ),
    );
  }
}
