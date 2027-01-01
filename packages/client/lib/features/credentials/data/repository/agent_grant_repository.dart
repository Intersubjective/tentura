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

  int _fetches = 0;

  @override
  Future<List<AgentGrant>> fetch() async {
    const label = 'MyAgentGrants';
    // Settings stays mounted under Sign-ins and both ask at once when the page
    // opens by its link. Ferry gives equal requests one stream, and neither
    // caller would get an answer: an id of its own keeps each one separate.
    final response = await _remote
        .request(
          GMyAgentGrantsReq(
            (request) => request.requestId = '$label ${_fetches++}',
          ),
        )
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
  Future<AgentOperationPage> fetchOperations(
    String grantId, {
    String? cursor,
  }) async {
    const label = 'AgentOperations';
    final response = await _remote
        .request(
          GAgentOperationsReq(
            (request) => request.vars
              ..grantId = grantId
              ..cursor = cursor,
          ),
        )
        .firstLinkResponse(label: label);
    final page = response.dataOrThrow(label: label).agentOperations;
    return (
      nextCursor: page.nextCursor,
      items: List<AgentOperation>.unmodifiable([
        for (final item in page.items)
          AgentOperation(
            id: item.id,
            createdAt: DateTime.parse(item.createdAt),
            effects: List.unmodifiable([
              for (final effect in item.effects)
                if (effect.removed)
                  const AgentOperationEffect.removedPerson()
                else
                  AgentOperationEffect(effect.name),
            ]),
            undoStatus: switch ((item.undone, item.undoable)) {
              (true, _) => AgentOperationUndoStatus.undone,
              (false, true) => AgentOperationUndoStatus.available,
              (false, false) => AgentOperationUndoStatus.unavailable,
            },
          ),
      ]),
    );
  }

  @override
  Future<void> undoOperation(String id, {bool confirmTrustLoss = false}) async {
    const label = 'AgentOperationUndo';
    final response = await _remote
        .request(
          GAgentOperationUndoReq(
            (request) => request.vars
              ..confirmTrustLoss = confirmTrustLoss ? true : null
              ..id = id,
          ),
        )
        .firstLinkResponse(label: label);
    if (!response.dataOrThrow(label: label).agentOperationUndo) {
      throw const ServerUnknownException();
    }
  }
}
