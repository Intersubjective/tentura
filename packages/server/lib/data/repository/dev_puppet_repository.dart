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
