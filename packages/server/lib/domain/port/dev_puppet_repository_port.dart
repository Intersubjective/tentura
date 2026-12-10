import '../entity/agent_auth.dart';

enum DevPuppetRefusalKind { notPuppet, devGrantRevoked }

final class DevPuppetPrincipalRefused implements Exception {
  const DevPuppetPrincipalRefused(this.kind);

  final DevPuppetRefusalKind kind;
}

abstract interface class DevPuppetRepositoryPort<Tx> {
  /// Uses the caller's already-open transaction for both rows. A duplicate
  /// registration fails rather than replacing an existing puppet or grant.
  Future<void> createGrantAndPuppet(
    Tx tx, {
    required String userId,
    required String runId,
    required String key,
  });

  Future<AgentPrincipal> resolvePrincipal(String userId);

  /// Like [resolvePrincipal], with the same grant snapshot for tool output.
  Future<({AgentPrincipal principal, AgentGrant grant})>
  resolvePrincipalWithGrant(
    String userId,
  );
}
