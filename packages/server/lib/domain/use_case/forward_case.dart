import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/coordination/resolve_forward_parent_edge.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/forward_attribution_method.dart';
import 'package:tentura_server/domain/entity/forward_batch_create_result.dart';
import 'package:tentura_server/domain/entity/forward_delivery_result.dart';
import 'package:tentura_server/domain/entity/forward_edge_entity.dart';
import 'package:tentura_server/domain/entity/forward_edge_created.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/capability_evidence_port.dart';
import 'package:tentura_server/domain/port/forward_attribution_repository_port.dart';
import 'package:tentura_server/domain/port/help_offer_repository_port.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/inbox_repository_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/policy/beacon_forward_policy.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/policy/post_expiry_policy.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/utils/id.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/capability/capability_tag.dart';
import 'package:tentura_server/domain/exception_codes.dart';

import 'forward_preapproval_operation.dart';
import '_use_case_base.dart';

typedef _CheckedForward = ({
  List<String> recipients,
  List<String> blocked,
  String? parentEdgeId,
  BeaconEntity beacon,
});

@Singleton(order: 2)
final class ForwardCase extends UseCaseBase {
  ForwardCase(
    this._forwardEdgeRepository,
    this._forwardAttributionRepository,
    this._helpOfferRepository,
    this._inboxRepository,
    this._capabilityEvidence,
    this._beaconRepository,
    this._userBlockRepository,
    this._personVisibilityRepository,
    this._guard, {
    required super.env,
    required super.logger,
    this._postLock,
    this._preapprovals,
    this._attentionIntents,
    this._attention,
  });

  final ForwardEdgeRepositoryPort _forwardEdgeRepository;
  final ForwardAttributionRepositoryPort _forwardAttributionRepository;
  final HelpOfferRepositoryPort _helpOfferRepository;
  final InboxRepositoryPort _inboxRepository;
  final CapabilityEvidencePort _capabilityEvidence;
  final BeaconRepositoryPort _beaconRepository;
  final AttentionIntentCase? _attentionIntents;
  final TransactionalAttentionCase? _attention;
  final UserBlockRepositoryPort _userBlockRepository;
  final PersonVisibilityRepositoryPort _personVisibilityRepository;
  final BeaconAccessGuard _guard;
  final PostLockPort? _postLock;
  final ForwardPreapprovalOperation? _preapprovals;

  Future<bool> revokePreapproval({
    required String edgeId,
    required String senderId,
  }) async {
    final edge = await _forwardEdgeRepository.fetchById(edgeId);
    if (edge == null || edge.senderId != senderId) return false;
    return _attention!.runAction(
      actorUserId: senderId,
      action: (transaction) async {
        await _postLock!.lockForPostMutation(edge.beaconId);
        final beacon = await _beaconRepository.getBeaconById(
          beaconId: edge.beaconId,
        );
        _requireAuthor(beacon, senderId);
        return _preapprovals!.revoke(beacon, edge, transaction);
      },
    );
  }

  static void _requireAuthor(BeaconEntity beacon, String senderId) {
    BeaconKindPolicy.requireRequest(beacon);
    if (beacon.author.id != senderId) {
      throw const UnauthorizedException(
        description: 'Only the Request author can pre-approve',
      );
    }
  }

  /// Test hook: runs for a Post after the first beacon read and before the
  /// post lock is taken.
  @visibleForTesting
  Future<void> Function()? beforeLockForTest;

  void _validateReasonSlugs(List<String> slugs) {
    for (final slug in slugs) {
      if (!kAllowedCapabilitySlugs.contains(slug)) {
        throw ExceptionBase(
          code: const CapabilityExceptionCodes(
            CapabilityExceptionCode.invalidSlug,
          ),
          description: 'Unknown capability slug: $slug',
        );
      }
    }
  }

  Future<bool> cancelRequestShare({
    required String beaconId,
    required String senderId,
    required String recipientId,
  }) async {
    final edge = await _forwardEdgeRepository.findActiveEdge(
      beaconId: beaconId,
      senderId: senderId,
      recipientId: recipientId,
    );
    if (edge == null) return false;
    return _cancelForward(edge, requestOnly: true);
  }

  /// Cancel a forward edge (soft-delete).
  ///
  /// Returns false if the edge does not exist, does not belong to [senderId],
  /// has already been cancelled, has been read by the recipient, has been
  /// declined by the recipient, has been forwarded onward, or if the recipient
  /// has an active help offer.
  Future<bool> cancelForward({
    required String edgeId,
    required String senderId,
  }) async {
    final first = await _forwardEdgeRepository.fetchById(edgeId);
    if (first == null || first.senderId != senderId) return false;
    return _cancelForward(first, requestOnly: false);
  }

  Future<bool> _cancelForward(
    ForwardEdgeEntity first, {
    required bool requestOnly,
  }) async {
    final edgeId = first.id;
    final senderId = first.senderId;
    final beacon = await _beaconRepository.getBeaconById(
      beaconId: first.beaconId,
    );
    if (requestOnly) BeaconKindPolicy.requireRequest(beacon);
    final isPost = beacon.kind == BeaconKind.post;

    Future<ForwardEdgeEntity?> eligibleEdge() async {
      final edge = await _forwardEdgeRepository.fetchById(edgeId);
      if (edge == null || edge.senderId != senderId) return null;
      if (edge.cancelledAt != null) return null;
      if (edge.recipientReadAt != null) return null;
      if (edge.recipientRejected) return null;

      final hasChain = await _forwardEdgeRepository.existsWithParent(edgeId);
      if (hasChain) return null;

      final hasOffer = await _helpOfferRepository.hasActiveHelpOffer(
        beaconId: edge.beaconId,
        userId: edge.recipientId,
      );
      return hasOffer ? null : edge;
    }

    // Keep the Request fast refusal. Eligibility is checked again after the
    // same Request lock as pre-approval and offer, before cancelling.
    if (!isPost && await eligibleEdge() == null) return false;

    return _attention!.runAction(
      actorUserId: senderId,
      action: (_) async {
        if (isPost) {
          await _postLock!.lockForPostDelivery(
            first.beaconId,
            senderId: senderId,
          );
        } else {
          await _postLock?.lockForPostMutation(first.beaconId);
          await _preapprovals?.lockEdge(edgeId);
        }
        final edge = await eligibleEdge();
        if (edge == null) return false;
        await _forwardEdgeRepository.cancel(edgeId, senderId);
        // A recipient read can win after eligibility was checked. The
        // conditional cancel leaves that edge active; preserve its Activity.
        if ((await _forwardEdgeRepository.fetchById(edgeId))?.recipientReadAt !=
            null) {
          return false;
        }
        await _capabilityEvidence.reconcileForwardReasons(
          forwardEdgeId: edgeId,
          observerId: senderId,
          subjectId: edge.recipientId,
          slugs: const [],
        );
        // The locks above exclude other forwards and cancels of this item, so
        // the last of several cancels sees that nothing remains.
        final remains = await _forwardEdgeRepository
            .hasOrdinaryActiveInboundEdge(
              beaconId: edge.beaconId,
              recipientId: edge.recipientId,
            );
        if (!remains) {
          await _inboxRepository.markForwardCancelledForRecipient(
            beaconId: edge.beaconId,
            recipientId: edge.recipientId,
          );
        }
        return true;
      },
    );
  }

  /// Update the note on an existing forward edge.
  ///
  /// When [reasonSlugs] is `null`, the existing reason set is left unchanged.
  /// When [reasonSlugs] is non-null (including `const []`), the reason set is
  /// reconciled to that exact list.
  ///
  /// Returns false when the edge is not found, not owned by [senderId], or
  /// has already been cancelled.
  Future<bool> updateForward({
    required String edgeId,
    required String senderId,
    required String note,
    List<String>? reasonSlugs,
    bool requestOnly = false,
  }) async {
    final edge = await _forwardEdgeRepository.fetchById(edgeId);
    if (edge == null || edge.senderId != senderId) return false;
    if (edge.cancelledAt != null) return false;

    if (requestOnly) {
      BeaconKindPolicy.requireRequest(
        await _beaconRepository.getBeaconById(beaconId: edge.beaconId),
      );
    }
    return _attention!.runAction(
      actorUserId: senderId,
      action: (_) async {
        await _forwardEdgeRepository.updateNote(edgeId, senderId, note);

        if (reasonSlugs != null) {
          if (reasonSlugs.isNotEmpty) {
            _validateReasonSlugs(reasonSlugs);
          }
          await _capabilityEvidence.reconcileForwardReasons(
            forwardEdgeId: edgeId,
            observerId: senderId,
            subjectId: edge.recipientId,
            slugs: reasonSlugs,
          );
        }
        return true;
      },
    );
  }

  /// Stamps the viewer's own inbound forward edges for the Request as read,
  /// whatever their involvement access. Idempotent; the m0283 trigger tells
  /// only the sender.
  Future<bool> markForwardRead({
    required String beaconId,
    required String userId,
  }) async {
    final edges = await _forwardEdgeRepository.fetchActiveInboundEdges(
      beaconId: beaconId,
      recipientId: userId,
    );
    for (final edge in edges) {
      if (edge.recipientReadAt == null) {
        await _forwardEdgeRepository.markAsRead(edge.id, userId);
      }
    }
    return true;
  }

  /// #486 — the recipient's «Can't help» answer to a forwarded Request.
  ///
  /// Sets the viewer's Activity row to declined with their [message] (the
  /// forward edge's sender sees it, as before), and tells the author in the
  /// same transaction — the author is the one who has to find someone else.
  /// The note goes to the author's receipt and nowhere public. Only the
  /// first decline tells the author; re-saving the note does not repeat it.
  /// An earlier private dismissal is no answer: declining after it does tell.
  ///
  /// Returns false when the Request never reached the viewer, their row is
  /// already a closed-before-you-answered tombstone, or they hold an active
  /// help offer (they leave by withdrawing).
  Future<bool> cantHelp({
    required String beaconId,
    required String userId,
    String message = '',
  }) async {
    var note = message.trim();
    if (note.length > kInboxRejectionMessageMaxLength) {
      note = note.substring(0, kInboxRejectionMessageMaxLength);
    }
    final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    BeaconKindPolicy.requireRequest(beacon);
    return _attention!.runAction(
      actorUserId: userId,
      action: (transaction) async {
        final previous = await _inboxRepository.lockStatus(
          userId: userId,
          beaconId: beaconId,
        );
        if (previous == null ||
            previous == _inboxClosedBeforeResponse ||
            previous == _inboxDeletedBeforeResponse) {
          return false;
        }
        // Someone helping answers by withdrawing, not by «Can't help».
        if (await _helpOfferRepository.hasActiveHelpOffer(
          beaconId: beaconId,
          userId: userId,
        )) {
          return false;
        }
        final isNewAnswer = await _forwardEdgeRepository.recordCantHelp(
          beaconId: beaconId,
          recipientId: userId,
        );
        await _inboxRepository.setStatus(
          userId: userId,
          beaconId: beaconId,
          status: _inboxRejected,
          rejectionMessage: note,
        );
        if (isNewAnswer) {
          await transaction.record(
            await _attentionIntents!.forwardDeclined(
              beaconId: beaconId,
              declinerUserId: userId,
              authorId: beacon.author.id,
              note: note,
              sourceEventKey: 'forward_declined:${generateId('A')}',
            ),
          );
        }
        return true;
      },
    );
  }

  /// `inbox_item.status` values this case reads (client `InboxItemStatus`).
  static const _inboxRejected = 2;
  static const _inboxClosedBeforeResponse = 3;
  static const _inboxDeletedBeforeResponse = 4;

  /// Forward a beacon to one or more recipients atomically.
  ///
  /// [sharedReasonSlugs] applies the same reason slugs to every recipient.
  /// [perRecipientReasonSlugs] overrides reasons for specific recipients
  /// (keyed by recipientId). Omitting reasons (`null`) leaves each new edge's
  /// reason set untouched; an explicit empty list clears it.
  ///
  /// Returns delivery outcome for this forward action.
  Future<ForwardDeliveryResult> forward({
    required String senderId,
    required String beaconId,
    required List<String> recipientIds,
    bool preapprove = false,
    AgentOperationKey? agentOperation,
    String? context,
    String? parentEdgeId,
    List<String>? attributionParentEdgeIds,
    String sharedNote = '',
    Map<String, String>? perRecipientNotes,
    List<String>? sharedReasonSlugs,
    Map<String, List<String>>? perRecipientReasonSlugs,
    Map<String, ({String? tier, bool isExploration})>?
    perRecipientBandProvenance,
  }) async {
    if (recipientIds.isEmpty) {
      throw ArgumentError('recipientIds must not be empty');
    }

    if (attributionParentEdgeIds != null) {
      if (attributionParentEdgeIds.length > kMaxAttributionParents) {
        throw ArgumentError(
          'attributionParentEdgeIds must not exceed $kMaxAttributionParents',
        );
      }
      if (attributionParentEdgeIds.toSet().length !=
          attributionParentEdgeIds.length) {
        throw ArgumentError(
          'attributionParentEdgeIds must not contain duplicates',
        );
      }
    }

    final visibilityContext = context ?? '';

    final nonSelfRecipients = _nonSelfRecipients(senderId, recipientIds);
    final firstRead = await _beaconRepository.getBeaconById(
      beaconId: beaconId,
    );
    if (agentOperation != null) BeaconKindPolicy.requireRequest(firstRead);
    final isPost = firstRead.kind == BeaconKind.post;
    // #501: a Post carries no reasons and no explicit attribution (the picker
    // hides both, like `updateReasons` refuses a non-Request). They are
    // ignored rather than refused, so an old draft that still holds them
    // does not fail the forward.
    List<String>? reasonSlugsFor(String recipientId) => isPost
        ? null
        : perRecipientReasonSlugs?[recipientId] ?? sharedReasonSlugs;
    final explicitAttributionParents = isPost ? null : attributionParentEdgeIds;

    // Approval checks, like Post checks, must see the locked row.
    _CheckedForward? preChecked;
    if (!isPost && !preapprove) {
      preChecked = await _checkForward(
        senderId: senderId,
        beaconId: beaconId,
        nonSelfRecipients: nonSelfRecipients,
        visibilityContext: visibilityContext,
        parentEdgeId: parentEdgeId,
        rejectBlocked: false,
      );
    } else {
      await beforeLockForTest?.call();
    }

    final batchId = generateId('X');

    return _attention!.runAction(
      actorUserId: senderId,
      action: (transaction) async {
        if (preapprove || isPost) {
          if (preapprove) {
            await _postLock!.lockForPostMutation(beaconId);
          } else {
            await _postLock!.lockForPostDelivery(beaconId, senderId: senderId);
          }
          preChecked = await _checkForward(
            senderId: senderId,
            beaconId: beaconId,
            nonSelfRecipients: nonSelfRecipients,
            visibilityContext: visibilityContext,
            parentEdgeId: parentEdgeId,
            rejectBlocked: agentOperation == null,
          );
        }
        final checked = preChecked!;
        if (preapprove) _requireAuthor(checked.beacon, senderId);
        final batchResult = await _writeForward(
          transaction,
          checked,
          senderId: senderId,
          beaconId: beaconId,
          batchId: batchId,
          noteForRecipient: (id) => perRecipientNotes?[id] ?? sharedNote,
          context: context,
          clientParentEdgeId: parentEdgeId,
          attributionParentEdgeIds: explicitAttributionParents,
          reasonSlugsFor: reasonSlugsFor,
          perRecipientBandProvenance: perRecipientBandProvenance,
        );
        var upgraded = const <String>{};
        if (preapprove) {
          upgraded = await _preapprovals!.approveBatch(
            checked.beacon,
            batchResult,
            agentOperation,
            transaction,
          );
        }
        return ForwardDeliveryResult(
          batchId: batchId,
          deliveredRecipientIds: [
            for (final edge in batchResult.createdEdges) edge.recipientId,
            ...upgraded,
          ],
          availabilitySkippedRecipientIds:
              batchResult.availabilitySkippedRecipientIds,
          alreadyForwardedRecipientIds: [
            for (final id in batchResult.alreadyForwardedRecipientIds)
              if (!upgraded.contains(id)) id,
          ],
          blockedSkippedRecipientIds: checked.blocked,
        );
      },
    );
  }

  /// Delivers a saved Request within the caller's locked transaction.
  Future<PhantomForwardResolution> deliverPending({
    required AttentionTransaction transaction,
    required PhantomForwardClaim claim,
    required PhantomForwardDelivery delivery,
    required bool preapproved,
    required PhantomForwardDeliverySource source,
    LockStepHook? lockStepHook,
  }) async {
    final _CheckedForward checked;
    try {
      checked = await _checkForward(
        senderId: claim.senderId,
        beaconId: claim.beaconId,
        nonSelfRecipients: [delivery.recipientId],
        visibilityContext: '',
        parentEdgeId: claim.parentForwardEdgeId,
        rejectBlocked: true,
        inferParentEdge: false,
      );
      BeaconKindPolicy.requireRequest(checked.beacon);
    } on ExceptionBase {
      if (source == PhantomForwardDeliverySource.manualOffer) rethrow;
      return PhantomForwardLapsed.forwardNoLongerAllowed;
    }

    // Notes saved before length validation can exceed the edge limit.
    final note = String.fromCharCodes(
      delivery.note.runes.take(kForwardNoteMaxLength),
    );
    final batchId = generateId('X');
    await lockStepHook?.pause(LockStepHook.deliveryBeforeForwardInsert);
    final batch = await _writeForward(
      transaction,
      checked,
      senderId: claim.senderId,
      beaconId: claim.beaconId,
      batchId: batchId,
      noteForRecipient: (_) => note,
      clientParentEdgeId: claim.parentForwardEdgeId,
    );
    final edgeId =
        batch.createdEdges.singleOrNull?.edgeId ??
        batch.alreadyForwardedEdgeIds[delivery.recipientId];
    if (edgeId != null) {
      if (preapproved && claim.senderId == checked.beacon.author.id) {
        await _preapprovals!.approveBatch(
          checked.beacon,
          batch,
          null,
          transaction,
          pendingForwardId: claim.id,
        );
      }
      return PhantomForwardDelivered(
        edgeId,
        ForwardDeliveryResult(
          batchId: batchId,
          deliveredRecipientIds: [
            for (final edge in batch.createdEdges) edge.recipientId,
          ],
          availabilitySkippedRecipientIds:
              batch.availabilitySkippedRecipientIds,
          alreadyForwardedRecipientIds: batch.alreadyForwardedRecipientIds,
        ),
      );
    }
    if (batch.availabilitySkippedRecipientIds.contains(delivery.recipientId)) {
      return PhantomForwardLapsed.recipientPaused;
    }
    throw StateError(
      'Missing delivery outcome for pending forward ${claim.id}',
    );
  }

  Future<ForwardBatchCreateResult> _writeForward(
    AttentionTransaction transaction,
    _CheckedForward checked, {
    required String senderId,
    required String beaconId,
    required String batchId,
    required String Function(String recipientId) noteForRecipient,
    String? context,
    String? clientParentEdgeId,
    List<String>? attributionParentEdgeIds,
    List<String>? Function(String recipientId)? reasonSlugsFor,
    Map<String, ({String? tier, bool isExploration})>?
    perRecipientBandProvenance,
  }) async {
    final beacon = checked.beacon;
    final batchResult = await _forwardEdgeRepository.createBatch(
      beaconId: beaconId,
      senderId: senderId,
      recipientIds: checked.recipients,
      batchId: batchId,
      noteForRecipient: noteForRecipient,
      context: context,
      parentEdgeId: checked.parentEdgeId,
      onAfterEdgesInserted: () async {
        final hasOffer = await _helpOfferRepository.hasActiveHelpOffer(
          beaconId: beaconId,
          userId: senderId,
        );
        if (hasOffer) return;
        await _inboxRepository.upsertWatchingForSender(
          senderId: senderId,
          beaconId: beaconId,
          context: context,
        );
      },
    );
    final createdEdges = batchResult.createdEdges;

    for (final created in createdEdges) {
      final slugs = reasonSlugsFor?.call(created.recipientId);
      if (slugs == null) continue;
      if (slugs.isNotEmpty) {
        _validateReasonSlugs(slugs);
      }
      await _capabilityEvidence.reconcileForwardReasons(
        forwardEdgeId: created.edgeId,
        observerId: senderId,
        subjectId: created.recipientId,
        slugs: slugs,
      );
    }

    if (perRecipientBandProvenance != null) {
      _logBandConversion(
        beaconId: beaconId,
        createdEdges: createdEdges,
        perRecipientBandProvenance: perRecipientBandProvenance,
      );
    }

    if (createdEdges.isNotEmpty) {
      final insertedRecipientIds = createdEdges
          .map((edge) => edge.recipientId)
          .toList();
      await _recordAttributionIfEligible(
        beaconId: beaconId,
        senderId: senderId,
        batchId: batchId,
        clientParentEdgeId: clientParentEdgeId,
        attributionParentEdgeIds: attributionParentEdgeIds,
      );

      final intents = _attentionIntents;
      if (intents != null) {
        await transaction.record(
          await intents.relayReceived(
            beaconId: beaconId,
            senderId: senderId,
            beaconAuthorId: beacon.author.id,
            recipientIds: insertedRecipientIds,
            sourceEventKey: 'forward_batch:$batchId',
            beaconKind: beacon.kind,
            noteForRecipient: noteForRecipient,
          ),
        );
      }
    }
    return batchResult;
  }

  /// Recipient side of the Post gate, usable before the author opens a
  /// draft. Publication repeats the full check under the Post lock.
  Future<Set<String>> eligiblePostRecipients({
    required String senderId,
    required String beaconId,
    required Iterable<String> recipientIds,
  }) async {
    final visible = await _personVisibilityRepository.personVisiblePeerIds(
      viewerId: senderId,
      peerIds: recipientIds,
      context: '',
    );
    return visible.difference(await _dismissedRecipients(beaconId));
  }

  Future<Set<String>> _dismissedRecipients(String beaconId) async =>
      (await _inboxRepository.fetchRejectedUserIdsByBeacon(beaconId)).toSet();

  /// Runs the refusals of a Post [forward] without writing, so a publish can
  /// refuse before it commits the Post's status. The forward repeats them
  /// under the Post lock.
  Future<void> checkPostForward({
    required String senderId,
    required String beaconId,
    required List<String> recipientIds,
  }) => _checkForward(
    senderId: senderId,
    beaconId: beaconId,
    nonSelfRecipients: _nonSelfRecipients(senderId, recipientIds),
    visibilityContext: '',
    parentEdgeId: null,
    rejectBlocked: true,
  );

  Future<bool> canForwardRequestNow({
    required String beaconId,
    required String senderId,
  }) async =>
      await forwardableRequestContext(
        beaconId: beaconId,
        senderId: senderId,
      ) !=
      null;

  /// Null is a refusal; the empty string is the default visibility context.
  Future<String?> forwardableRequestContext({
    required String beaconId,
    required String senderId,
  }) async {
    try {
      final beacon = await _requireForwardableBeacon(beaconId, senderId);
      final endAt = beacon.endAt;
      if (beacon.kind != BeaconKind.request ||
          endAt != null && !endAt.isAfter(DateTime.now())) {
        return null;
      }
      return beacon.context ?? '';
    } on UnauthorizedException {
      return null;
    } on IdNotFoundException {
      return null;
    } on PostNotOpenException {
      return null;
    }
  }

  /// For a preview only. [forward] checks the live recipients again.
  Future<({Set<String> alreadyShared, Set<String> dismissed})>
  recipientRestrictions({
    required String beaconId,
    required String senderId,
  }) async {
    final edges = await _forwardEdgeRepository.fetchByBeaconId(beaconId);
    return (
      alreadyShared: {
        for (final edge in edges)
          if (edge.senderId == senderId) edge.recipientId,
      },
      dismissed: await _dismissedRecipients(beaconId),
    );
  }

  /// Whether [beaconId] is [senderId]'s own unpublished draft Request. Only
  /// the author's own drafts answer true, so this never reveals another
  /// user's draft.
  Future<bool> isOwnDraftRequest({
    required String beaconId,
    required String senderId,
  }) async {
    try {
      final beacon = await _beaconRepository.getBeaconById(
        beaconId: beaconId,
        filterByUserId: senderId,
      );
      return beacon.author.id == senderId &&
          beacon.kind == BeaconKind.request &&
          beacon.status == BeaconStatus.draft;
    } on IdNotFoundException {
      return false;
    }
  }

  /// Checks an outgoing Request under the caller's transaction locks. The
  /// content guard also checks blocks between the sender and the author.
  Future<String?> checkPhantomForward({
    required String beaconId,
    required String senderId,
    bool preapprove = false,
    AgentOperationKey? agentOperation,
  }) async {
    // Lock inbound grants before reading access so a concurrent cancellation
    // cannot invalidate the edge used to admit this forward.
    final inbound = await _forwardEdgeRepository.lockActiveInboundEdges(
      beaconId: beaconId,
      recipientId: senderId,
    );
    final beacon = await _requireForwardableBeacon(beaconId, senderId);
    BeaconKindPolicy.requireRequest(beacon);
    if (preapprove) {
      _requireAuthor(beacon, senderId);
      if (agentOperation != null) {
        await _preapprovals!.requireGrant(senderId, agentOperation);
      }
    }
    if (senderId == beacon.author.id) return null;
    return resolveForwardParentEdgeId(
      clientParentEdgeId: null,
      activeInboundEdges: inbound,
      senderId: senderId,
      authorId: beacon.author.id,
    );
  }

  List<String> _nonSelfRecipients(String senderId, List<String> recipientIds) {
    final nonSelf = recipientIds.where((id) => id != senderId).toList();
    if (nonSelf.isEmpty) {
      throw ArgumentError('recipientIds must not contain only the sender');
    }
    return nonSelf;
  }

  /// Block filter, read gate, forward policy, mutual visibility and parent
  /// edge. A hidden recipient is dropped and returned in `blocked`; with
  /// [rejectBlocked] it fails the forward instead.
  Future<_CheckedForward> _checkForward({
    required String senderId,
    required String beaconId,
    required List<String> nonSelfRecipients,
    required String visibilityContext,
    required String? parentEdgeId,
    required bool rejectBlocked,
    bool inferParentEdge = true,
  }) async {
    final hidden = await _userBlockRepository.hiddenPeerIds(
      viewerId: senderId,
      peerIds: nonSelfRecipients,
    );
    if (rejectBlocked && hidden.isNotEmpty) {
      throw const UnauthorizedException(
        description: 'Recipient is not available for forwarding',
      );
    }
    final recipients = nonSelfRecipients
        .where((id) => !hidden.contains(id))
        .toList();
    final blocked = {
      for (final id in nonSelfRecipients)
        if (hidden.contains(id)) id,
    }.toList();

    final beacon = await _requireForwardableBeacon(beaconId, senderId);
    final resolvedParentEdgeId = !inferParentEdge && parentEdgeId == null
        ? null
        : resolveForwardParentEdgeId(
            clientParentEdgeId: parentEdgeId,
            activeInboundEdges: await _forwardEdgeRepository
                .fetchActiveInboundEdges(
                  beaconId: beaconId,
                  recipientId: senderId,
                ),
            senderId: senderId,
            authorId: beacon.author.id,
          );

    if (recipients.isNotEmpty) {
      final visible = await _personVisibilityRepository.personVisiblePeerIds(
        viewerId: senderId,
        peerIds: recipients,
        context: visibilityContext,
      );
      if (recipients.any((id) => !visible.contains(id))) {
        throw const UnauthorizedException(
          description: 'Direct request routing requires mutual visibility',
        );
      }
      // #730: a person who dismissed the request is not forwarded it again;
      // the author can still invite them (People › Invite, a separate path).
      final dismissed = await _dismissedRecipients(beaconId);
      if (recipients.any(dismissed.contains)) {
        throw const UnauthorizedException(
          description: 'Recipient dismissed this request',
        );
      }
    }

    return (
      recipients: recipients,
      blocked: blocked,
      parentEdgeId: resolvedParentEdgeId,
      beacon: beacon,
    );
  }

  Future<BeaconEntity> _requireForwardableBeacon(
    String beaconId,
    String senderId,
  ) async {
    if (!await _guard.canReadContent(
      beaconId: beaconId,
      viewerId: senderId,
    )) {
      throw const UnauthorizedException(
        description: 'Sender cannot read request content',
      );
    }

    final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    if (!beacon.allowsForward ||
        await isExpiredPost(_beaconRepository, beacon)) {
      if (beacon.kind == BeaconKind.post) {
        throw const PostNotOpenException();
      }
      throw const UnauthorizedException(
        description: 'Request does not allow forwarding',
      );
    }
    if (!BeaconForwardPolicy.canForward(beacon: beacon, senderId: senderId)) {
      throw const UnauthorizedException(
        description: 'Forwarding is off for this post',
      );
    }
    return beacon;
  }

  /// §21 telemetry: forwards initiated from a band row vs the main list,
  /// split by tier and by exploration slot. Counts only — never recipient
  /// user ids.
  void _logBandConversion({
    required String beaconId,
    required List<ForwardEdgeCreated> createdEdges,
    required Map<String, ({String? tier, bool isExploration})>
    perRecipientBandProvenance,
  }) {
    final buckets = <String, int>{};
    for (final created in createdEdges) {
      final provenance = perRecipientBandProvenance[created.recipientId];
      final key = provenance == null
          ? 'main_list'
          : provenance.isExploration
          ? 'exploration'
          : (provenance.tier ?? 'unknown');
      buckets[key] = (buckets[key] ?? 0) + 1;
    }
    if (buckets.isEmpty) return;
    final summary = buckets.entries.map((e) => '${e.key}=${e.value}').join(' ');
    logger.info('forward_band_conversion beacon=$beaconId $summary');
  }

  Future<void> _recordAttributionIfEligible({
    required String beaconId,
    required String senderId,
    required String batchId,
    required String? clientParentEdgeId,
    required List<String>? attributionParentEdgeIds,
  }) async {
    final priorBatches = await _forwardEdgeRepository.countPriorOutgoingBatches(
      beaconId: beaconId,
      senderId: senderId,
      batchId: batchId,
    );
    if (priorBatches > 0) {
      logger.info(
        'attribution_dropped_not_first_episode beacon=$beaconId sender=$senderId',
      );
      return;
    }

    final inbound = await _forwardEdgeRepository.lockActiveInboundEdges(
      beaconId: beaconId,
      recipientId: senderId,
    );
    final inboundIds = inbound.map((e) => e.id).toSet();

    if (attributionParentEdgeIds != null &&
        attributionParentEdgeIds.isNotEmpty) {
      for (final id in attributionParentEdgeIds) {
        if (!inboundIds.contains(id)) {
          throw const UnauthorizedException(
            description: 'Invalid attribution parent forward edge',
          );
        }
      }
      final weight = 1.0 / attributionParentEdgeIds.length;
      final method = attributionParentEdgeIds.length == 1
          ? ForwardAttributionMethod.explicitSingle
          : ForwardAttributionMethod.explicitMultiple;
      await _forwardAttributionRepository.record(
        batchId: batchId,
        weightByParentEdgeId: {
          for (final id in attributionParentEdgeIds) id: weight,
        },
        method: method,
      );
      return;
    }

    if (clientParentEdgeId != null) {
      if (!inboundIds.contains(clientParentEdgeId)) {
        return;
      }
      await _forwardAttributionRepository.record(
        batchId: batchId,
        weightByParentEdgeId: {clientParentEdgeId: 1.0},
        method: ForwardAttributionMethod.openedVia,
      );
    }
  }
}
