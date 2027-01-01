import '../entity/agent_grant.dart';
import '../entity/agent_operation.dart';

abstract interface class AgentGrantRepositoryPort {
  Future<List<AgentGrant>> fetch();

  Future<void> update(AgentGrant grant);

  Future<void> revoke(String id);

  Future<AgentOperationPage> fetchOperations(String grantId, {String? cursor});

  Future<void> undoOperation(String id, {bool confirmTrustLoss = false});
}
