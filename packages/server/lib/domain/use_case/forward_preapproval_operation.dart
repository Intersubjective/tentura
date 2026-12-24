import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/utils/id.dart';

import '../entity/beacon_entity.dart';
import '../entity/forward_batch_create_result.dart';
import '../entity/forward_edge_entity.dart';
import '../exception.dart';
import '../port/agent_operation_port.dart';
import '../port/forward_preapproval_port.dart';
import '../port/user_block_repository_port.dart';
import 'admission_operation.dart';
import 'attention_intent_case.dart';
import 'transactional_attention_case.dart';

/// Both arrival orders use the same confirmation, under the Request lock and
/// in the transaction of the person who supplied the second confirmation.
@Singleton(order: 1)
final class ForwardPreapprovalOperation {
  const ForwardPreapprovalOperation(
    this._repository,
    this._blocks,
    this._admission,
    this._intents,
  );

  final ForwardPreapprovalPort _repository;
  final UserBlockRepositoryPort _blocks;
  final AdmissionOperation _admission;
  final AttentionIntentCase _intents;

  Future<void> lockEdge(String edgeId) => _repository.lockEdge(edgeId);

  Future<String?> lockLive(BeaconEntity beacon, String recipient) =>
      _repository.lockLive(beacon.id, beacon.author.id, recipient);

  Future<bool> revoke(
    BeaconEntity beacon,
    ForwardEdgeEntity edge,
    AttentionTransaction transaction,
  ) async {
    if (await lockLive(beacon, edge.recipientId) != edge.id) return false;
    // If both confirmations already exist, admission wins over a late revoke.
    final message = await _repository.lockPendingOfferMessage(
      beacon.id,
      edge.recipientId,
    );
    if (message != null &&
        await admit(
          beacon: beacon,
          edgeId: edge.id,
          helperId: edge.recipientId,
          actorId: beacon.author.id,
          message: message,
          transaction: transaction,
        )) {
      return false;
    }
    return _repository.revoke(edge.id);
  }

  /// An agent pays for an existing edge only when the approval changed it.
  Future<Set<String>> approveBatch(
    BeaconEntity beacon,
    ForwardBatchCreateResult batch,
    AgentOperationKey? operation,
    AttentionTransaction transaction, {
    String? pendingForwardId,
  }) async {
    // INSERT already owns the new rows. Lock every re-share before offers.
    for (final id in batch.alreadyForwardedEdgeIds.values) {
      await lockEdge(id);
    }
    final edges = {
      ...batch.alreadyForwardedEdgeIds,
      for (final edge in batch.createdEdges) edge.recipientId: edge.edgeId,
    };
    final approved = <String, String>{};
    for (final edge in edges.entries) {
      final changed = pendingForwardId == null
          ? await _repository.approve(edge.value, operation)
          : await _repository.carryApproval(edge.value, pendingForwardId);
      if (changed) approved[edge.key] = edge.value;
    }
    final offers = <String, String>{};
    for (final user in approved.keys) {
      final message = await _repository.lockPendingOfferMessage(
        beacon.id,
        user,
      );
      if (message != null) offers[user] = message;
    }
    await requireGrant(beacon.author.id, operation);
    for (final edge in approved.entries) {
      final message = offers[edge.key];
      if (message != null) {
        await admit(
          beacon: beacon,
          edgeId: edge.value,
          helperId: edge.key,
          actorId: beacon.author.id,
          message: message,
          transaction: transaction,
        );
      }
    }
    return {
      if (operation != null)
        for (final id in batch.alreadyForwardedRecipientIds)
          if (approved.containsKey(id)) id,
    };
  }

  Future<void> requireGrant(
    String ownerId,
    AgentOperationKey? operation,
  ) async {
    if (operation != null &&
        !await _repository.lockAuthorizedGrant(ownerId, operation)) {
      throw const UnauthorizedException(
        description: 'Grant cannot pre-approve shares',
      );
    }
  }

  Future<bool> admit({
    required BeaconEntity beacon,
    required String edgeId,
    required String helperId,
    required String actorId,
    required String message,
    required AttentionTransaction transaction,
  }) async {
    if (!beacon.status.isOpenFamily ||
        beacon.status == BeaconStatus.enoughHelp ||
        await _blocks.isBlockedPair(a: beacon.author.id, b: helperId)) {
      return false;
    }
    await _admission.admitWithConfirmations(
      beacon: beacon,
      helperId: helperId,
      confirmingAuthorId: beacon.author.id,
      preapprovedShare: true,
      actorId: actorId,
      transaction: transaction,
      attention: () => _intents.offerAccepted(
        receiverId: helperId,
        beaconId: beacon.id,
        actorUserId: beacon.author.id,
        sourceEventKey: 'admission:${generateId('A')}',
        beaconTitle: beacon.title,
        bodyExcerpt: message,
      ),
    );
    await _repository.consume(edgeId);
    return true;
  }
}
