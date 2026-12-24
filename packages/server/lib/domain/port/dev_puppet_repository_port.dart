import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../entity/agent_auth.dart';

enum DevPuppetRefusalKind { notPuppet, devGrantRevoked }

final class DevPuppetPrincipalRefused implements Exception {
  const DevPuppetPrincipalRefused(this.kind);

  final DevPuppetRefusalKind kind;
}

typedef DevPuppetAccount = ({String userId, String runId, String key});

String devPuppetEmail(String runId, String key) {
  // Encode the pair unambiguously before hashing. Keep the local part at
  // most 64 ASCII characters and compatible with the QA email sink.
  final digest = sha256.convert(utf8.encode(jsonEncode([runId, key])));
  return 'dev-${digest.toString().substring(0, 60)}@test.tentura.local';
}

abstract interface class DevPuppetAccountPort {
  /// Serializes the quota check and replay lookup for the lifetime of the
  /// caller's transaction.
  Future<void> lockCreation();
  Future<int> countCreatedToday();
  Future<DevPuppetAccount?> findByKey({
    required String runId,
    required String key,
  });
  Future<bool> isPuppet(String userId);
  Future<void> register(DevPuppetAccount puppet);
  Future<List<DevPuppetAccount>> list({String? runId});
}

abstract interface class DevPuppetLoginPort {
  /// Stores a link only if the account is a puppet.
  Future<bool> storeLoginLink({
    required String userId,
    required String tokenHash,
    required Duration lifetime,
  });

  /// Atomically claims an unused, unexpired link and returns its account.
  /// The calling transaction must remain open until session creation finishes.
  Future<String?> claimLoginLink(String tokenHash);

  /// Keeps the puppet membership valid until the caller's transaction ends.
  Future<bool> lockLoginPuppet(String userId);
}

abstract interface class DevPuppetRepositoryPort<Tx>
    implements DevPuppetAccountPort, DevPuppetLoginPort {
  /// Uses the caller's already-open transaction for both rows. A duplicate
  /// registration fails rather than replacing an existing puppet or grant.
  Future<void> createGrantAndPuppet(
    Tx tx, {
    required String userId,
    required String runId,
    required String key,
  });

  Future<String?> findEmailByUserId(String userId);

  Future<AgentPrincipal> resolvePrincipal(String userId);

  /// Like [resolvePrincipal], with the same grant snapshot for tool output.
  Future<({AgentPrincipal principal, AgentGrant grant})>
  resolvePrincipalWithGrant(
    String userId,
  );
}
