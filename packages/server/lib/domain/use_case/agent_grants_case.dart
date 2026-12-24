import '../entity/agent_auth.dart';
import '../exception.dart';
import '../port/agent_auth_repository_port.dart';

typedef ConnectedAssistant = ({
  AgentGrant grant,
  String? clientName,
  bool verified,
  int preapprovalCount,
});

final class AgentGrantsCase {
  const AgentGrantsCase(this._repository);

  final AgentAuthRepositoryPort _repository;

  Future<List<ConnectedAssistant>> list(String userId) async {
    final grants = await _repository.listGrants(userId, includeRevoked: true);
    final counts = await _repository.livePreapprovalCounts(userId);
    final clients = <String, ({String? name, bool verified})?>{};
    final assistants = <ConnectedAssistant>[];
    for (final grant in grants) {
      final clientId = grant.consent.clientId;
      final client = clients[clientId] ??= await _repository
          .readClientPresentation(clientId);
      assistants.add((
        grant: grant,
        preapprovalCount: counts[grant.consent.id] ?? 0,
        clientName: client?.name,
        verified: client?.verified ?? false,
      ));
    }
    return assistants;
  }

  Future<bool> update(
    String userId,
    String id,
    List<String> scopes,
    AgentGrantPolicy policy,
    String version,
  ) async {
    if (!await _repository.narrowGrant(
      userId: userId,
      grantId: id,
      scopes: scopes,
      policy: policy,
      version: version,
    )) {
      throw const IdWrongException(
        description:
            'Grant has changed, is unavailable or its scopes cannot be widened',
      );
    }
    return true;
  }

  Future<bool> revoke(String userId, String id) async {
    if (!await _repository.revokeGrant(
      userId: userId,
      grantId: id,
      at: DateTime.timestamp(),
    )) {
      throw IdNotFoundException(id: id);
    }
    return true;
  }
}
