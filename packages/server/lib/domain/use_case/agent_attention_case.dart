import '../entity/agent_auth.dart';
import '../port/agent_attention_port.dart';
import '../port/agent_operation_port.dart';
import '../port/attention_ack_port.dart';
import '../port/attention_reconciliation_port.dart';
import '../port/mutating_unit_of_work_port.dart';

final class AgentAttentionCase {
  const AgentAttentionCase(
    this._windows,
    this._receipts,
    this._reconciliation,
    this._transactions,
  );

  final AgentAttentionPort _windows;
  final AttentionAckPort _receipts;
  final AttentionReconciliationPort _reconciliation;
  final MutatingUnitOfWorkPort _transactions;

  Future<AgentAttentionPage> page(
    AgentPrincipal principal,
    AgentAttentionCursor? after,
    int limit,
  ) => _transactions.run(
    actorUserId: principal.userId,
    action: () async {
      await _reconciliation.settleObsoleteHelpOfferObligations(
        accountId: principal.userId,
      );
      return _windows.page(principal, after, limit);
    },
  );

  Future<AgentOperationResult?> acknowledge({
    required String userId,
    required String windowId,
    required List<String> receiptIds,
    required AgentOperationPort operations,
    required AgentOperationKey key,
    required AgentOperationAcquired claim,
  }) => _transactions.run(
    actorUserId: userId,
    action: () async {
      if (!await _windows.acknowledge(key.grantId, windowId)) {
        await operations.releaseForRetry(key, claim.fence);
        return null;
      }
      await _receipts.markSeen(accountId: userId, ids: receiptIds);
      final result = AgentOperationResult({'window_id': windowId});
      await operations.complete(key, claim.fence, result);
      return result;
    },
  );
}
