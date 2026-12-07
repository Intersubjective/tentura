import '../entity/agent_grant.dart';

abstract interface class AgentGrantRepositoryPort {
  Future<List<AgentGrant>> fetch();

  Future<void> update(AgentGrant grant);

  Future<void> revoke(String id);
}
