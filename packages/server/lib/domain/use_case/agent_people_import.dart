import '../exception.dart';
import '../port/agent_operation_port.dart';
import '../port/phantom_repository_port.dart';
import '../util/agent_operation_digest.dart';

/// One leased private import. The batch already keys its receipts by chunk
/// index; the downstream operation ID names the whole selection.
final class AgentPeopleImport {
  const AgentPeopleImport(this.operations, this.key, this.claim);

  final AgentOperationPort operations;
  final AgentOperationKey key;
  final AgentOperationAcquired claim;

  String get clientOpId => deriveAgentOperationKey(
    key.grantId,
    key.tool,
    key.operationId,
    0,
    128,
  );

  Future<void> commit({
    required int chunkIndex,
    required int length,
    required AgentChunkTransaction transact,
    required Future<PhantomImportChunk> Function() write,
  }) => operations.commitChunk(
    key,
    fence: claim.fence,
    chunkIndex: chunkIndex,
    transact: transact,
    mutate: () async {
      final (:created, :existing) = await write();
      // A refused row has no entity to audit. Don't commit a partial chunk.
      if (created.length + existing.length != length) {
        throw const PhantomCapReachedException();
      }
      var next = 0;
      return [
        for (var i = 0; i < length; i++)
          AgentOperationEffect(
            kind: AgentEffectKind.phantom,
            entityId: existing[i] ?? created[next++].id,
            outcome: existing.containsKey(i)
                ? AgentEffectOutcome.skipped
                : AgentEffectOutcome.created,
          ),
      ];
    },
    // Private writes have no outward budget. Email checks settle in write().
    settleBudget: () async {},
  );
}
