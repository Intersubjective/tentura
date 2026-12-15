import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/exception/server_exception.dart';

import '../../domain/entity/agent_grant.dart';
import '../../domain/entity/agent_operation.dart';
import '../../domain/port/agent_grant_repository_port.dart';
import '../gql/_g/agent_grants.req.gql.dart';

@LazySingleton(as: AgentGrantRepositoryPort)
class AgentGrantRepository implements AgentGrantRepositoryPort {
  AgentGrantRepository(this._remote);

  final RemoteRequestClient _remote;

  @override
  Future<List<AgentGrant>> fetch() async {
    const label = 'MyAgentGrants';
    final response = await _remote
        .request(GMyAgentGrantsReq())
        .firstLinkResponse(label: label);
    final grants = response.dataOrThrow(label: label).myAgentGrants;
    if (grants == null) return const [];
    return grants.map((grant) {
      final lastUsed = grant.lastUsedAt;
      return AgentGrant(
        id: grant.id,
        version: grant.version,
        clientName: grant.clientName,
        verified: grant.verified,
        scopes: grant.scopes?.toList() ?? const [],
        policy: AgentGrantPolicy(
          confirmMode: AgentConfirmMode.values.firstWhere(
            (mode) => mode.wireValue == grant.policy.confirmMode,
          ),
          admissionMode: AgentAdmissionMode.values.firstWhere(
            (mode) => mode.wireValue == grant.policy.admissionMode,
          ),
          dailyOutwardBudget: grant.policy.dailyOutwardBudget,
        ),
        lastUsedAt: lastUsed == null ? null : DateTime.parse(lastUsed),
        revoked: grant.revoked,
        preapprovalCount: grant.preapprovalCount,
      );
    }).toList();
  }

  @override
  Future<void> update(AgentGrant grant) async {
    const label = 'AgentGrantUpdate';
    final response = await _remote
        .request(
          GAgentGrantUpdateReq(
            (request) => request.vars
              ..id = grant.id
              ..version = grant.version
              ..scopes.replace(grant.scopes)
              ..confirmMode = grant.policy.confirmMode.wireValue
              ..admissionMode = grant.policy.admissionMode.wireValue
              ..dailyOutwardBudget = grant.policy.dailyOutwardBudget,
          ),
        )
        .firstLinkResponse(label: label);
    if (!response.dataOrThrow(label: label).agentGrantUpdate) {
      throw const ServerUnknownException();
    }
  }

  @override
  Future<void> revoke(String id) async {
    const label = 'AgentGrantRevoke';
    final response = await _remote
        .request(GAgentGrantRevokeReq((request) => request.vars.id = id))
        .firstLinkResponse(label: label);
    if (!response.dataOrThrow(label: label).agentGrantRevoke) {
      throw const ServerUnknownException();
    }
  }

  @override
  Future<List<AgentOperation>> fetchOperations(String grantId) async {
    const label = 'AgentOperations';
    final response = await _remote
        .request(
          GAgentOperationsReq((request) => request.vars.grantId = grantId),
        )
        .firstLinkResponse(label: label);
    final items = response.dataOrThrow(label: label).agentOperations.items;
    return List.unmodifiable(
      items.map(
        (item) => AgentOperation(
          id: item.id,
          effectNames: List.unmodifiable(
            item.effects.map((effect) => effect.name),
          ),
          undoStatus: switch ((item.undone, item.undoable)) {
            (true, _) => AgentOperationUndoStatus.undone,
            (false, true) => AgentOperationUndoStatus.available,
            (false, false) => AgentOperationUndoStatus.unavailable,
          },
        ),
      ),
    );
  }

  @override
  Future<void> undoOperation(String id) async {
    const label = 'AgentOperationUndo';
    final response = await _remote
        .request(GAgentOperationUndoReq((request) => request.vars.id = id))
        .firstLinkResponse(label: label);
    if (!response.dataOrThrow(label: label).agentOperationUndo) {
      throw const ServerUnknownException();
    }
  }
}
