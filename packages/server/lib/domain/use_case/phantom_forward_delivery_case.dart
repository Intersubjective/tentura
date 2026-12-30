import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import '../entity/beacon_kind.dart';
import '../entity/forward_delivery_result.dart';
import '../entity/phantom_pending_forward.dart';
import '../exception.dart';
import '../port/lock_step_hook.dart';
import '../port/owner_graph_transaction_port.dart';
import '../port/phantom_pending_forward_repository_port.dart';
import '../port/post_lock_port.dart';
import 'forward_case.dart';
import 'transactional_attention_case.dart';

@lazySingleton
final class PhantomForwardDeliveryCase {
  const PhantomForwardDeliveryCase(
    this._ownerGraph,
    this._postLock,
    this._pendingForwards,
    this._attention,
    this._forward,
    this._logger, {
    this._lockStepHook,
  });

  final OwnerGraphTransactionPort _ownerGraph;
  final PostLockPort _postLock;
  final PhantomPendingForwardRepositoryPort _pendingForwards;
  final TransactionalAttentionCase _attention;
  final ForwardCase _forward;
  final Logger _logger;
  final LockStepHook? _lockStepHook;

  Future<void> sweep() async => deliver(await _pendingForwards.findClaims());

  Future<void> deliver(Iterable<PhantomForwardClaim> claims) async {
    for (final claim in claims) {
      try {
        await _deliverClaim(claim);
      } on Object catch (error, stackTrace) {
        // The transaction rolls back, preserving the claim for recovery.
        _logger.severe(
          'Could not deliver pending forward ${claim.id}',
          error,
          stackTrace,
        );
      }
    }
  }

  Future<bool> confirm({
    required String senderId,
    required String id,
    String? mergeId,
  }) async {
    await confirmForward(senderId: senderId, id: id, mergeId: mergeId);
    return true;
  }

  Future<ForwardDeliveryResult> confirmForward({
    required String senderId,
    required String id,
    required String? mergeId,
    ({String beaconId, String? recipientId})? expectedTarget,
    BeaconKind? expectedKind,
  }) async {
    final resolution = await _settle(
      senderId,
      () => _readOfferClaim(
        senderId,
        id,
        mergeId,
        expectedTarget: expectedTarget,
      ),
      source: PhantomForwardDeliverySource.manualOffer,
      expectedKind: expectedKind,
    );
    return switch (resolution) {
      PhantomForwardDelivered(:final result) => result,
      _ => throw StateError('No delivery result for confirmed forward $id'),
    };
  }

  Future<bool> cancel({
    required String senderId,
    required String id,
    required String mergeId,
  }) => _ownerGraph.run({senderId}, senderId, (scope) async {
    final claim = await _readOfferClaim(senderId, id, mergeId);
    await _pendingForwards.hideOfferPrompt(
      scope,
      senderId: senderId,
      beaconId: claim.beaconId,
      id: id,
      mergeId: mergeId,
    );
    return true;
  });

  Future<PhantomForwardClaim> _readOfferClaim(
    String senderId,
    String id,
    String? mergeId, {
    ({String beaconId, String? recipientId})? expectedTarget,
  }) async {
    final offer = await _pendingForwards.findById(senderId: senderId, id: id);
    if (offer == null ||
        offer.state != PhantomPendingForwardState.offered ||
        (mergeId != null && offer.mergeId != mergeId) ||
        (expectedTarget != null &&
            (offer.beaconId != expectedTarget.beaconId ||
                (expectedTarget.recipientId != null &&
                    offer.recipientId != expectedTarget.recipientId)))) {
      throw IdNotFoundException(id: id);
    }
    return (
      id: id,
      senderId: senderId,
      beaconId: offer.beaconId,
      parentForwardEdgeId: offer.parentForwardEdgeId,
      mergeId: offer.mergeId,
    );
  }

  Future<void> _deliverClaim(PhantomForwardClaim claim) async {
    await _settle(
      claim.senderId,
      () => claim,
      source: PhantomForwardDeliverySource.inviteClaim,
    );
  }

  Future<PhantomForwardResolution?> _settle(
    String senderId,
    FutureOr<PhantomForwardClaim> Function() readClaim, {
    required PhantomForwardDeliverySource source,
    BeaconKind? expectedKind,
  }) => _ownerGraph.run(
    {senderId},
    senderId,
    (scope) => _attention.runAction(
      actorUserId: senderId,
      action: (transaction) async {
        final claim = await readClaim();
        final preapproved = await _pendingForwards.lockPreapprovedRequest(
          scope,
          claim,
        );
        await _postLock.lockForPostDelivery(
          claim.beaconId,
          senderId: senderId,
        );
        await _lockStepHook?.pause(LockStepHook.deliveryAfterPostLock);
        await _pendingForwards.lockDeliveryRecipient(scope, claim);
        final parentIsLive = await _pendingForwards.lockParentChain(
          scope,
          claim,
        );
        final target = await _pendingForwards.lockDelivery(
          scope,
          claim,
          source: source,
        );
        final confirming = source == PhantomForwardDeliverySource.manualOffer;
        if (confirming &&
            (target is! PhantomForwardDelivery ||
                (expectedKind != null && target.kind != expectedKind))) {
          throw IdNotFoundException(id: claim.id);
        }
        if (target == null) return null;

        final resolution = switch (target) {
          PhantomForwardRecipientGone() => PhantomForwardLapsed.recipientGone,
          PhantomForwardDelivery() when !parentIsLive =>
            PhantomForwardLapsed.parentUnavailable,
          PhantomForwardDelivery() => await _forward.deliverPending(
            transaction: transaction,
            claim: claim,
            delivery: target,
            preapproved: preapproved,
            source: source,
            lockStepHook: _lockStepHook,
          ),
        };
        if (confirming && resolution is PhantomForwardLapsed) {
          throw UnauthorizedException(
            description: resolution == PhantomForwardLapsed.parentUnavailable
                ? 'Invalid parent forward edge for sender'
                : 'Recipient is not available for forwarding',
          );
        }
        await _pendingForwards.resolve(
          scope,
          claim,
          resolution,
          source: source,
        );
        if (target is PhantomForwardDelivery &&
            target.kind == BeaconKind.request &&
            resolution is PhantomForwardLapsed) {
          await _pendingForwards.recordJoinerCard(scope, claim, target);
        }
        return resolution;
      },
    ),
  );
}
