import 'package:tentura_root/domain/deadline_date.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/coordination/withdraw_reason.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';

/// Recipient-specific projection policy. Every output is persisted so reads do
/// not reconstruct event-time role or relationship state.
class AttentionPolicy {
  const AttentionPolicy();

  AttentionReceiptProjection project({
    required AttentionEventType eventType,
    required String recipientId,
    required Set<AttentionRecipientReason> recipientReasons,
    required AttentionRecipientRoleFacts role,
    String? actorDisplayName,
    BeaconKind beaconKind = BeaconKind.request,
  }) {
    AttentionEventTypeCatalog.assertDeclared(eventType);

    if (recipientId.isEmpty || recipientReasons.isEmpty) {
      throw ArgumentError('recipientId and recipientReasons must be non-empty');
    }
    if (eventType.isBeaconScoped) {
      final beaconId = role.beaconId?.trim();
      if (beaconId == null || beaconId.isEmpty) {
        throw ArgumentError('Beacon-scoped attention requires a beacon id');
      }
      if (!recipientReasons.any((reason) => reason.isBeaconRelationship)) {
        throw ArgumentError(
          'Beacon-scoped attention requires an event-time Beacon relationship',
        );
      }
    }

    final suppression = _suppression(eventType, recipientReasons);
    final accessPolicy = _accessPolicy(eventType, role);
    final destination = _destination(eventType, role, accessPolicy);
    final preference = suppression == AttentionSuppressionClass.noisy
        ? _preferenceClass(eventType)
        : null;
    final requiresAction = _requiresAction(eventType, recipientReasons);
    final personal = isPersonal(
      eventType: eventType,
      recipientId: recipientId,
      recipientReasons: recipientReasons,
      actorUserId: role.actorUserId,
    );

    return AttentionReceiptProjection(
      category: _category(eventType, suppression, beaconKind),
      suppressionClass: suppression,
      inAppPreferenceClass: preference,
      accessPolicy: accessPolicy,
      destination: destination,
      presentationKey: _presentationKey(eventType, role),
      presentationPayload: _presentationPayload(
        eventType,
        role,
        personal: personal,
        actorDisplayName: actorDisplayName,
      ),
      requiresAction: requiresAction,
      attentionThreadKey: requiresAction
          ? _threadKey(eventType, recipientId, role)
          : null,
    );
  }

  AttentionSuppressionClass _suppression(
    AttentionEventType eventType,
    Set<AttentionRecipientReason> reasons,
  ) => switch (eventType) {
    AttentionEventType.helpOfferSubmitted =>
      reasons.contains(AttentionRecipientReason.authorOfBeacon)
          ? AttentionSuppressionClass.mandatory
          : AttentionSuppressionClass.standard,
    AttentionEventType.offerAccepted ||
    AttentionEventType.offerDeclined ||
    AttentionEventType.offerRemoved ||
    AttentionEventType.commitmentReleased ||
    AttentionEventType.needsMe ||
    AttentionEventType.staleReminder => AttentionSuppressionClass.mandatory,
    AttentionEventType.blockerOpened =>
      reasons.contains(AttentionRecipientReason.affectedParticipant) ||
              reasons.contains(AttentionRecipientReason.targetOfAsk)
          ? AttentionSuppressionClass.mandatory
          : AttentionSuppressionClass.standard,
    AttentionEventType.requestStatusChanged =>
      reasons.any(_isActiveRequestParticipant)
          ? AttentionSuppressionClass.standard
          : AttentionSuppressionClass.noisy,
    AttentionEventType.beaconHierarchyStatusChanged =>
      reasons.any(_isActiveRequestParticipant)
          ? AttentionSuppressionClass.standard
          : AttentionSuppressionClass.noisy,
    AttentionEventType.coordinationChanged => AttentionSuppressionClass.noisy,
    AttentionEventType.deadlineChanged ||
    AttentionEventType.obligationEnded => AttentionSuppressionClass.standard,
    AttentionEventType.deadlineReminder => AttentionSuppressionClass.mandatory,
    AttentionEventType.postExpiringSoon => AttentionSuppressionClass.standard,
    AttentionEventType.closureDraftReminder ||
    AttentionEventType.requestStale ||
    AttentionEventType.closureOpened ||
    AttentionEventType.closureFinalized ||
    AttentionEventType.closureCancelled => AttentionSuppressionClass.standard,
    AttentionEventType.relayReceived ||
    AttentionEventType.roomMessagePosted ||
    AttentionEventType.postFirstResponse ||
    AttentionEventType.postRequestCreated ||
    AttentionEventType.mutualConnectionFormed ||
    AttentionEventType.inviteAccepted ||
    AttentionEventType.blockerResolved ||
    AttentionEventType.promiseMade ||
    AttentionEventType.promiseWithdrawn ||
    AttentionEventType.commitmentAccepted ||
    AttentionEventType.commitmentResolved ||
    AttentionEventType.commitmentCancelled ||
    AttentionEventType.batonAsked ||
    AttentionEventType.batonTaken ||
    AttentionEventType.batonAllAnswered ||
    AttentionEventType.batonPartnerAsked ||
    AttentionEventType.batonPartnerAnswered ||
    AttentionEventType.authorInviteReceived ||
    AttentionEventType.authorInviteAccepted ||
    AttentionEventType.authorInviteDeclined ||
    AttentionEventType.helpWithdrawn ||
    AttentionEventType.forwardDeclined ||
    AttentionEventType.forwardHelped => AttentionSuppressionClass.standard,
    AttentionEventType.commitmentRedirected =>
      AttentionSuppressionClass.mandatory,
    AttentionEventType.planStepDue ||
    AttentionEventType.planStepTurn ||
    AttentionEventType.planChangePending => AttentionSuppressionClass.mandatory,
    AttentionEventType.planStepReminder ||
    AttentionEventType.planStepOverdue ||
    AttentionEventType.planStepLate ||
    AttentionEventType.planCantMake ||
    AttentionEventType.planStepUnassigned => AttentionSuppressionClass.standard,
    AttentionEventType.planEdited ||
    AttentionEventType.planStepDone => AttentionSuppressionClass.noisy,
  };

  bool _isActiveRequestParticipant(AttentionRecipientReason reason) =>
      reason == AttentionRecipientReason.authorOfBeacon ||
      reason == AttentionRecipientReason.activeParticipant ||
      reason == AttentionRecipientReason.affectedParticipant ||
      reason == AttentionRecipientReason.admittedRoomMember ||
      reason == AttentionRecipientReason.roomModeratorOrSteward;

  NotificationCategory _category(
    AttentionEventType eventType,
    AttentionSuppressionClass suppression,
    BeaconKind beaconKind,
  ) => switch (eventType) {
    AttentionEventType.relayReceived => categoryOf(
      NotificationKind.newRelay,
      beaconKind: beaconKind,
    ),
    AttentionEventType.helpOfferSubmitted ||
    AttentionEventType.offerAccepted ||
    AttentionEventType.offerDeclined ||
    AttentionEventType.offerRemoved ||
    AttentionEventType.commitmentReleased ||
    AttentionEventType.needsMe ||
    AttentionEventType.staleReminder => NotificationCategory.asksOfMe,
    AttentionEventType.obligationEnded ||
    AttentionEventType.blockerResolved => NotificationCategory.unblocksMe,
    AttentionEventType.commitmentAccepted ||
    AttentionEventType.commitmentResolved => NotificationCategory.unblocksMe,
    AttentionEventType.commitmentRedirected => NotificationCategory.asksOfMe,
    AttentionEventType.mutualConnectionFormed ||
    AttentionEventType.inviteAccepted => NotificationCategory.connections,
    AttentionEventType.roomMessagePosted ||
    AttentionEventType.postFirstResponse ||
    AttentionEventType.postExpiringSoon ||
    AttentionEventType.postRequestCreated ||
    AttentionEventType.requestStatusChanged ||
    AttentionEventType.beaconHierarchyStatusChanged ||
    AttentionEventType.blockerOpened ||
    AttentionEventType.promiseMade ||
    AttentionEventType.promiseWithdrawn ||
    AttentionEventType.coordinationChanged ||
    AttentionEventType.commitmentCancelled ||
    AttentionEventType.batonAsked ||
    AttentionEventType.batonTaken ||
    AttentionEventType.batonAllAnswered ||
    AttentionEventType.batonPartnerAsked ||
    AttentionEventType.batonPartnerAnswered ||
    AttentionEventType.authorInviteReceived ||
    AttentionEventType.authorInviteAccepted ||
    AttentionEventType.authorInviteDeclined ||
    AttentionEventType.helpWithdrawn ||
    AttentionEventType.forwardDeclined ||
    AttentionEventType.forwardHelped => NotificationCategory.coordination,
    AttentionEventType.deadlineChanged => NotificationCategory.coordination,
    AttentionEventType.deadlineReminder ||
    AttentionEventType.closureOpened ||
    AttentionEventType.closureDraftReminder ||
    AttentionEventType.requestStale => NotificationCategory.asksOfMe,
    AttentionEventType.closureFinalized ||
    AttentionEventType.closureCancelled => NotificationCategory.unblocksMe,
    AttentionEventType.planStepDue ||
    AttentionEventType.planChangePending ||
    AttentionEventType.planStepReminder ||
    AttentionEventType.planStepOverdue => NotificationCategory.asksOfMe,
    AttentionEventType.planStepTurn => NotificationCategory.unblocksMe,
    AttentionEventType.planStepLate ||
    AttentionEventType.planCantMake ||
    AttentionEventType.planStepUnassigned => NotificationCategory.coordination,
    AttentionEventType.planEdited ||
    AttentionEventType.planStepDone => NotificationCategory.ambient,
  };

  AttentionAccessPolicy _accessPolicy(
    AttentionEventType eventType,
    AttentionRecipientRoleFacts role,
  ) => switch (eventType) {
    AttentionEventType.offerDeclined ||
    AttentionEventType.offerRemoved ||
    AttentionEventType.commitmentReleased =>
      role.canReadBeaconContent
          ? AttentionAccessPolicy.beaconContent
          : AttentionAccessPolicy.recipientSafe,
    AttentionEventType.mutualConnectionFormed ||
    AttentionEventType.inviteAccepted => AttentionAccessPolicy.profile,
    AttentionEventType.relayReceived ||
    AttentionEventType.helpOfferSubmitted ||
    AttentionEventType.offerAccepted ||
    AttentionEventType.roomMessagePosted ||
    AttentionEventType.postFirstResponse ||
    AttentionEventType.postRequestCreated ||
    AttentionEventType.requestStatusChanged ||
    AttentionEventType.beaconHierarchyStatusChanged ||
    AttentionEventType.obligationEnded ||
    AttentionEventType.needsMe ||
    AttentionEventType.blockerOpened ||
    AttentionEventType.blockerResolved ||
    AttentionEventType.promiseMade ||
    AttentionEventType.promiseWithdrawn ||
    AttentionEventType.coordinationChanged ||
    AttentionEventType.staleReminder ||
    AttentionEventType.commitmentAccepted ||
    AttentionEventType.commitmentResolved ||
    AttentionEventType.commitmentCancelled ||
    AttentionEventType.commitmentRedirected ||
    AttentionEventType.batonAsked ||
    AttentionEventType.batonTaken ||
    AttentionEventType.batonAllAnswered ||
    AttentionEventType.batonPartnerAsked ||
    AttentionEventType.batonPartnerAnswered ||
    AttentionEventType.authorInviteReceived ||
    AttentionEventType.authorInviteAccepted ||
    AttentionEventType.authorInviteDeclined ||
    AttentionEventType.helpWithdrawn ||
    AttentionEventType.forwardDeclined ||
    AttentionEventType.forwardHelped => AttentionAccessPolicy.beaconContent,
    AttentionEventType.deadlineChanged ||
    AttentionEventType.deadlineReminder ||
    AttentionEventType.postExpiringSoon ||
    AttentionEventType.closureDraftReminder ||
    AttentionEventType.requestStale => AttentionAccessPolicy.beaconContent,
    AttentionEventType.planStepDue ||
    AttentionEventType.planStepTurn ||
    AttentionEventType.planChangePending ||
    AttentionEventType.planStepReminder ||
    AttentionEventType.planStepOverdue ||
    AttentionEventType.planStepLate ||
    AttentionEventType.planCantMake ||
    AttentionEventType.planStepUnassigned ||
    AttentionEventType.planEdited ||
    AttentionEventType.planStepDone => AttentionAccessPolicy.beaconContent,
    AttentionEventType.closureOpened ||
    AttentionEventType.closureFinalized ||
    AttentionEventType.closureCancelled =>
      role.canReadBeaconContent
          ? AttentionAccessPolicy.beaconContent
          : AttentionAccessPolicy.recipientSafe,
  };

  AttentionDestination _destination(
    AttentionEventType eventType,
    AttentionRecipientRoleFacts role,
    AttentionAccessPolicy accessPolicy,
  ) {
    if (accessPolicy == AttentionAccessPolicy.recipientSafe) {
      return AttentionDestination(
        kind: AttentionDestinationKind.safeTerminal,
        targetEntityId: role.targetEntityId ?? role.beaconId,
      );
    }
    return switch (eventType) {
      AttentionEventType.relayReceived ||
      AttentionEventType.requestStatusChanged ||
      AttentionEventType.postRequestCreated ||
      AttentionEventType.authorInviteReceived ||
      AttentionEventType.forwardDeclined ||
      AttentionEventType.forwardHelped => AttentionDestination(
        kind: AttentionDestinationKind.beacon,
        targetEntityId: role.beaconId,
      ),
      AttentionEventType.helpOfferSubmitted ||
      AttentionEventType.offerDeclined ||
      AttentionEventType.offerRemoved ||
      AttentionEventType.commitmentReleased ||
      AttentionEventType.authorInviteAccepted ||
      AttentionEventType.authorInviteDeclined ||
      AttentionEventType.helpWithdrawn => AttentionDestination(
        kind: AttentionDestinationKind.beaconPeopleOffer,
        targetEntityId: role.targetEntityId,
      ),
      AttentionEventType.offerAccepted ||
      AttentionEventType.needsMe ||
      AttentionEventType.blockerOpened ||
      AttentionEventType.blockerResolved ||
      AttentionEventType.promiseMade ||
      AttentionEventType.promiseWithdrawn ||
      AttentionEventType.coordinationChanged ||
      AttentionEventType.staleReminder ||
      AttentionEventType.commitmentAccepted ||
      AttentionEventType.commitmentResolved ||
      AttentionEventType.commitmentCancelled ||
      AttentionEventType.commitmentRedirected => AttentionDestination(
        kind: AttentionDestinationKind.beaconRoom,
        targetEntityId: role.coordinationItemId,
      ),
      AttentionEventType.deadlineChanged ||
      AttentionEventType.deadlineReminder ||
      AttentionEventType.postExpiringSoon ||
      AttentionEventType.closureOpened ||
      AttentionEventType.closureDraftReminder ||
      AttentionEventType.closureFinalized ||
      AttentionEventType.closureCancelled ||
      AttentionEventType.requestStale => AttentionDestination(
        kind: AttentionDestinationKind.beacon,
        targetEntityId: role.beaconId,
      ),
      AttentionEventType.planStepDue ||
      AttentionEventType.planStepTurn ||
      AttentionEventType.planChangePending ||
      AttentionEventType.planStepReminder ||
      AttentionEventType.planStepOverdue ||
      AttentionEventType.planStepLate ||
      AttentionEventType.planCantMake ||
      AttentionEventType.planStepUnassigned ||
      AttentionEventType.planEdited ||
      AttentionEventType.planStepDone => AttentionDestination(
        kind: AttentionDestinationKind.beacon,
        targetEntityId: role.beaconId,
      ),
      AttentionEventType.roomMessagePosted ||
      AttentionEventType.postFirstResponse ||
      AttentionEventType.batonAsked ||
      AttentionEventType.batonTaken ||
      AttentionEventType.batonAllAnswered ||
      AttentionEventType.batonPartnerAsked ||
      AttentionEventType.batonPartnerAnswered => AttentionDestination(
        kind: AttentionDestinationKind.beaconRoomMessage,
        targetEntityId: role.messageId,
      ),
      AttentionEventType.beaconHierarchyStatusChanged => AttentionDestination(
        kind: AttentionDestinationKind.beaconRoomMessage,
        targetEntityId: role.messageId,
      ),
      AttentionEventType.obligationEnded => AttentionDestination(
        kind: AttentionDestinationKind.beacon,
        targetEntityId: role.beaconId,
      ),
      AttentionEventType.mutualConnectionFormed ||
      AttentionEventType.inviteAccepted => AttentionDestination(
        kind: AttentionDestinationKind.profile,
        targetEntityId: role.targetEntityId,
      ),
    };
  }

  AttentionPreferenceClass? _preferenceClass(AttentionEventType eventType) =>
      switch (eventType) {
        AttentionEventType.coordinationChanged =>
          AttentionPreferenceClass.coordinationChurn,
        AttentionEventType.commitmentCancelled =>
          AttentionPreferenceClass.coordinationChurn,
        AttentionEventType.planEdited || AttentionEventType.planStepDone =>
          AttentionPreferenceClass.coordinationChurn,
        AttentionEventType.requestStatusChanged ||
        AttentionEventType.beaconHierarchyStatusChanged =>
          AttentionPreferenceClass.requestProgress,
        _ => null,
      };

  bool _requiresAction(
    AttentionEventType eventType,
    Set<AttentionRecipientReason> reasons,
  ) => switch (eventType) {
    AttentionEventType.helpOfferSubmitted => reasons.contains(
      AttentionRecipientReason.authorOfBeacon,
    ),
    AttentionEventType.relayReceived => false,
    AttentionEventType.offerAccepted => false,
    AttentionEventType.offerDeclined => false,
    AttentionEventType.offerRemoved => false,
    AttentionEventType.roomMessagePosted => false,
    AttentionEventType.postFirstResponse => false,
    AttentionEventType.postRequestCreated => false,
    AttentionEventType.requestStatusChanged => false,
    AttentionEventType.beaconHierarchyStatusChanged => false,
    AttentionEventType.obligationEnded => false,
    AttentionEventType.mutualConnectionFormed => false,
    AttentionEventType.inviteAccepted => false,
    AttentionEventType.needsMe => false,
    AttentionEventType.blockerOpened => false,
    AttentionEventType.blockerResolved => false,
    AttentionEventType.promiseMade => false,
    AttentionEventType.promiseWithdrawn => false,
    AttentionEventType.coordinationChanged => false,
    AttentionEventType.staleReminder => false,
    AttentionEventType.commitmentAccepted => false,
    AttentionEventType.commitmentResolved => false,
    AttentionEventType.commitmentCancelled => false,
    AttentionEventType.commitmentRedirected => false,
    AttentionEventType.commitmentReleased => false,
    AttentionEventType.deadlineChanged => false,
    AttentionEventType.deadlineReminder => false,
    AttentionEventType.postExpiringSoon => false,
    AttentionEventType.closureOpened => false,
    AttentionEventType.closureDraftReminder => false,
    AttentionEventType.closureFinalized => false,
    AttentionEventType.closureCancelled => false,
    AttentionEventType.requestStale => false,
    AttentionEventType.batonAsked => false,
    AttentionEventType.batonTaken => false,
    AttentionEventType.batonAllAnswered => false,
    AttentionEventType.batonPartnerAsked => false,
    AttentionEventType.batonPartnerAnswered => false,
    AttentionEventType.authorInviteReceived => false,
    AttentionEventType.authorInviteAccepted => false,
    AttentionEventType.authorInviteDeclined => false,
    // Plan obligations (§4.6): only the step's assignee owes the act.
    AttentionEventType.planStepDue ||
    AttentionEventType.planStepTurn ||
    AttentionEventType.planChangePending => reasons.contains(
      AttentionRecipientReason.planStepAssignee,
    ),
    AttentionEventType.planStepReminder => false,
    AttentionEventType.planStepOverdue => false,
    AttentionEventType.planStepLate => false,
    AttentionEventType.planCantMake => false,
    AttentionEventType.planStepUnassigned => false,
    AttentionEventType.planEdited => false,
    AttentionEventType.planStepDone => false,
    AttentionEventType.helpWithdrawn => false,
    AttentionEventType.forwardDeclined ||
    AttentionEventType.forwardHelped => false,
  };

  /// U11 / D16 — the placement of a receipt, decided by the producer.
  ///
  /// Kept beside [logicalTaskKey] rather than inside
  /// [AttentionReceiptProjection] for the same reason that one is: it is a
  /// single persisted scalar the dispatcher writes, not part of the
  /// recipient-role projection, and every recipient of an event shares it.
  ///
  /// Exactly one event family is `timelineOnly` today, and it is the one R7
  /// is about. `beaconHierarchyStatusChanged` is emitted at the *destination*
  /// Request of a hierarchy lifecycle delivery — the parent of a child whose
  /// status moved, or a descendant of an ancestor that moved. The notice has
  /// to exist so the destination's log is complete, but the event belongs to
  /// the Request it happened on: the destination must not gain a dot, a count
  /// or a new position because of it.
  ///
  /// This mirrors `placement` in `docs/contracts/updates-event-contract.json`;
  /// `updates_event_contract_test.dart` asserts the two agree for every
  /// declared variant, so a contract edit cannot silently diverge from the
  /// code that writes the column.
  AttentionPlacement placement(AttentionEventType eventType) =>
      switch (eventType) {
        AttentionEventType.beaconHierarchyStatusChanged =>
          AttentionPlacement.timelineOnly,
        _ => AttentionPlacement.primary,
      };

  /// #189 — the recipient reasons that make a receipt *personal*: somebody
  /// did this to you, by name, rather than to everyone on the Request.
  ///
  /// Mirrors the reasons named by the variants marked `personal: true` in
  /// `docs/contracts/updates-event-contract.json`;
  /// `updates_event_contract_test.dart` asserts the two agree.
  static const personalRecipientReasons = {
    AttentionRecipientReason.forwardRecipient,
    AttentionRecipientReason.directedChatTarget,
    AttentionRecipientReason.targetOfAsk,
    AttentionRecipientReason.batonCandidate,
    AttentionRecipientReason.batonPartner,
    AttentionRecipientReason.postAuthor,
    AttentionRecipientReason.affectedParticipant,
    AttentionRecipientReason.authorInvitee,
    AttentionRecipientReason.authorInviter,
  };

  /// #189 — whether this event type can be personal at all. State changes,
  /// reminders and churn never are, whoever receives them: «personal» is a
  /// person addressing you, not the Request moving.
  bool canBePersonal(AttentionEventType eventType) => switch (eventType) {
    AttentionEventType.relayReceived ||
    AttentionEventType.offerAccepted ||
    AttentionEventType.offerDeclined ||
    AttentionEventType.offerRemoved ||
    AttentionEventType.commitmentReleased ||
    AttentionEventType.roomMessagePosted ||
    AttentionEventType.postFirstResponse ||
    AttentionEventType.needsMe ||
    AttentionEventType.blockerOpened ||
    AttentionEventType.promiseMade ||
    AttentionEventType.promiseWithdrawn ||
    AttentionEventType.commitmentAccepted ||
    AttentionEventType.commitmentCancelled ||
    AttentionEventType.commitmentRedirected ||
    AttentionEventType.batonAsked ||
    AttentionEventType.batonPartnerAsked ||
    AttentionEventType.authorInviteReceived ||
    AttentionEventType.authorInviteAccepted ||
    AttentionEventType.authorInviteDeclined => true,
    AttentionEventType.helpOfferSubmitted ||
    AttentionEventType.requestStatusChanged ||
    AttentionEventType.beaconHierarchyStatusChanged ||
    AttentionEventType.obligationEnded ||
    AttentionEventType.mutualConnectionFormed ||
    AttentionEventType.inviteAccepted ||
    AttentionEventType.blockerResolved ||
    AttentionEventType.coordinationChanged ||
    AttentionEventType.staleReminder ||
    AttentionEventType.commitmentResolved ||
    AttentionEventType.deadlineChanged ||
    AttentionEventType.deadlineReminder ||
    AttentionEventType.postExpiringSoon ||
    AttentionEventType.postRequestCreated ||
    AttentionEventType.closureOpened ||
    AttentionEventType.closureDraftReminder ||
    AttentionEventType.closureFinalized ||
    AttentionEventType.closureCancelled ||
    AttentionEventType.requestStale ||
    AttentionEventType.batonTaken ||
    AttentionEventType.batonAllAnswered ||
    AttentionEventType.batonPartnerAnswered ||
    AttentionEventType.planStepDue ||
    AttentionEventType.planStepTurn ||
    AttentionEventType.planChangePending ||
    AttentionEventType.planStepReminder ||
    AttentionEventType.planStepOverdue ||
    AttentionEventType.planStepLate ||
    AttentionEventType.planCantMake ||
    AttentionEventType.planStepUnassigned ||
    AttentionEventType.planEdited ||
    AttentionEventType.planStepDone ||
    // Who-did-what updates tell the author what happened to their Request;
    // nobody addressed them by name.
    AttentionEventType.helpWithdrawn ||
    AttentionEventType.forwardDeclined ||
    AttentionEventType.forwardHelped => false,
  };

  /// #189 — personal = a human actor other than the recipient, an event type
  /// that [canBePersonal], and a [personalRecipientReasons] reason. Decided
  /// by why the recipient got the event, never by its type alone: a blocker
  /// on your own item is personal, the same blocker heard as a room member is
  /// not.
  bool isPersonal({
    required AttentionEventType eventType,
    required String recipientId,
    required Set<AttentionRecipientReason> recipientReasons,
    required String? actorUserId,
  }) {
    final actor = actorUserId?.trim() ?? '';
    if (actor.isEmpty || actor == recipientId) return false;
    if (!canBePersonal(eventType)) return false;
    return recipientReasons.any(personalRecipientReasons.contains);
  }

  /// #189 — a state-like event: only its latest value matters, so a newer
  /// one of the same kind supersedes it on a card's change line. Mirrors
  /// `stateLike` in the contract.
  bool isStateLike(AttentionEventType eventType) => switch (eventType) {
    AttentionEventType.requestStatusChanged ||
    AttentionEventType.beaconHierarchyStatusChanged ||
    AttentionEventType.deadlineChanged ||
    AttentionEventType.closureOpened ||
    AttentionEventType.closureFinalized ||
    AttentionEventType.closureCancelled => true,
    _ => false,
  };

  /// #189 / owner rule «For You carries only what can be skipped» — a
  /// reminder about the recipient's *own* duty. It stays in the Request's
  /// Timeline and on My Work, and never speaks on For You. Mirrors
  /// `ownDutyReminder` in the contract.
  bool isOwnDutyReminder(AttentionEventType eventType) => switch (eventType) {
    AttentionEventType.staleReminder ||
    AttentionEventType.requestStale ||
    AttentionEventType.closureDraftReminder ||
    AttentionEventType.deadlineReminder ||
    // Request plan (#220, owner rule D12): what the viewer is obliged or
    // nudged to do about a plan step never reaches For You.
    AttentionEventType.planStepDue ||
    AttentionEventType.planStepTurn ||
    AttentionEventType.planChangePending ||
    AttentionEventType.planStepReminder ||
    AttentionEventType.planStepOverdue => true,
    _ => false,
  };

  /// The presentation keys of every [isOwnDutyReminder] event — what the For
  /// You read path filters on (`AttentionDismissibleSql.forYouEligible`).
  static final Set<String> ownDutyReminderPresentationKeys = {
    for (final eventType in AttentionEventType.values)
      if (const AttentionPolicy().isOwnDutyReminder(eventType))
        const AttentionPolicy()._presentationKey(
          eventType,
          const AttentionRecipientRoleFacts(),
        ),
  };

  /// The stable identity of the *task* an obligation is about, excluding the
  /// generation — D03: `event family + beaconId + subjectId + recipientId`.
  ///
  /// Deliberately not [_threadKey]: that one keeps its legacy meaning and can
  /// omit the Request when the subject is a coordination item. Here the
  /// Request is always part of the key, so the same person offering help on
  /// two Requests holds two distinct tasks.
  ///
  /// The subject is what a *generation* is allowed to vary over, so it differs
  /// per obligation variant (U07a: there is exactly one):
  ///
  /// * `helpOfferSubmitted` — subject is the **helper**, so withdrawing and
  ///   offering again is a new generation of the author's one standing task,
  ///   not a second obligation.
  ///
  /// Returns `null` for anything that is not a live obligation; those receipts
  /// must leave both columns NULL (m0178 `notification_outbox__logical_task_chk`).
  String? logicalTaskKey({
    required AttentionEventType eventType,
    required String recipientId,
    required Set<AttentionRecipientReason> recipientReasons,
    required AttentionRecipientRoleFacts role,
  }) {
    if (!_requiresAction(eventType, recipientReasons)) return null;
    final beaconId = role.beaconId;
    if (beaconId == null || beaconId.isEmpty) {
      throw ArgumentError('Live obligation requires a Request');
    }
    final subject = switch (eventType) {
      AttentionEventType.helpOfferSubmitted => role.targetEntityId,
      // A step obligation is one task per step: a new start time or a new
      // generation of «your turn» renews it rather than adding a second.
      AttentionEventType.planStepDue ||
      AttentionEventType.planStepTurn => role.coordinationItemId,
      // One pending confirmation per person and Request, renewed by every
      // revision that touches their steps (P7).
      AttentionEventType.planChangePending => beaconId,
      // A new obligation variant must declare what its generations vary over
      // before it can be written; silently reusing the Request would collapse
      // unrelated tasks onto one key.
      _ => null,
    };
    if (subject == null || subject.isEmpty) {
      throw ArgumentError(
        'No logical task subject declared for ${eventType.name}',
      );
    }
    return [
      'v1',
      eventType.name,
      Uri.encodeComponent(beaconId),
      Uri.encodeComponent(subject),
      Uri.encodeComponent(recipientId),
    ].join('|');
  }

  String _threadKey(
    AttentionEventType eventType,
    String recipientId,
    AttentionRecipientRoleFacts role,
  ) {
    final subject =
        role.coordinationItemId ?? role.targetEntityId ?? role.beaconId;
    if (subject == null || subject.isEmpty) {
      throw ArgumentError('Live obligation requires a stable subject');
    }
    return [
      'v1',
      eventType.name,
      Uri.encodeComponent(subject),
      Uri.encodeComponent(recipientId),
    ].join('|');
  }

  String _presentationKey(
    AttentionEventType eventType,
    AttentionRecipientRoleFacts role,
  ) => switch (eventType) {
    AttentionEventType.relayReceived => 'relay_received',
    AttentionEventType.helpOfferSubmitted => 'help_offer_submitted',
    AttentionEventType.offerAccepted => 'offer_accepted',
    AttentionEventType.offerDeclined => 'offer_declined',
    AttentionEventType.offerRemoved => 'offer_removed',
    AttentionEventType.commitmentReleased => 'commitment_released',
    AttentionEventType.roomMessagePosted => 'room_message_posted',
    AttentionEventType.postFirstResponse => 'post_first_response',
    AttentionEventType.postExpiringSoon => 'post_expiring_soon',
    AttentionEventType.postRequestCreated => 'post_request_created',
    AttentionEventType.requestStatusChanged => 'request_status_changed',
    AttentionEventType.beaconHierarchyStatusChanged =>
      'beacon_hierarchy_status_changed',
    AttentionEventType.obligationEnded => 'obligation_ended',
    AttentionEventType.mutualConnectionFormed => 'mutual_connection_formed',
    AttentionEventType.inviteAccepted => 'invite_accepted',
    AttentionEventType.needsMe => 'needs_me',
    AttentionEventType.blockerOpened => 'blocker_opened',
    AttentionEventType.blockerResolved => 'blocker_resolved',
    AttentionEventType.promiseMade => 'promise_made',
    AttentionEventType.promiseWithdrawn => 'promise_withdrawn',
    AttentionEventType.coordinationChanged => 'coordination_changed',
    AttentionEventType.staleReminder => 'stale_reminder',
    AttentionEventType.commitmentAccepted => 'commitment_accepted',
    AttentionEventType.commitmentResolved => 'commitment_resolved',
    AttentionEventType.commitmentCancelled => 'commitment_cancelled',
    AttentionEventType.commitmentRedirected => 'commitment_redirected',
    AttentionEventType.deadlineChanged => 'deadline_changed',
    AttentionEventType.deadlineReminder => 'deadline_reminder',
    AttentionEventType.closureOpened =>
      role.canReadBeaconContent
          ? 'closure_opened'
          : 'closure_opened_bookmark_only',
    AttentionEventType.closureDraftReminder => 'closure_draft_reminder',
    AttentionEventType.closureFinalized => 'closure_finalized',
    AttentionEventType.closureCancelled => 'closure_cancelled',
    AttentionEventType.requestStale => 'request_stale',
    AttentionEventType.batonAsked => 'baton_asked',
    AttentionEventType.batonTaken => 'baton_taken',
    AttentionEventType.batonAllAnswered => 'baton_all_answered',
    AttentionEventType.batonPartnerAsked => 'baton_partner_asked',
    AttentionEventType.batonPartnerAnswered => 'baton_partner_answered',
    AttentionEventType.authorInviteReceived => 'author_invite_received',
    AttentionEventType.authorInviteAccepted => 'author_invite_accepted',
    AttentionEventType.authorInviteDeclined => 'author_invite_declined',
    AttentionEventType.planStepDue => 'plan_step_due',
    AttentionEventType.planStepTurn => 'plan_step_turn',
    AttentionEventType.planChangePending => 'plan_change_pending',
    AttentionEventType.planStepReminder => 'plan_step_reminder',
    AttentionEventType.planStepOverdue => 'plan_step_overdue',
    AttentionEventType.planStepLate => 'plan_step_late',
    AttentionEventType.planCantMake => 'plan_cant_make',
    AttentionEventType.planStepUnassigned => 'plan_step_unassigned',
    AttentionEventType.planEdited => 'plan_edited',
    AttentionEventType.planStepDone => 'plan_step_done',
    AttentionEventType.helpWithdrawn => 'help_withdrawn',
    AttentionEventType.forwardDeclined => 'forward_declined',
    AttentionEventType.forwardHelped => 'forward_helped',
  };

  Map<String, Object?> _presentationPayload(
    AttentionEventType eventType,
    AttentionRecipientRoleFacts role, {
    required bool personal,
    String? actorDisplayName,
  }) {
    final payload = <String, Object?>{
      'eventType': eventType.name,
      // #189 — the «вам» zone of a For You card. Always written, so a client
      // can tell "not personal" from a receipt written before the field
      // existed (m0237 backfills those).
      'personal': personal,
    };
    if (role.forwardHelped case final helped?) {
      payload.addAll(helped.toPayload());
    }
    final values = <String, String?>{
      'actorUserId': _safeId(role.actorUserId),
      'beaconId': _safeId(role.beaconId),
      'coordinationItemId': _safeId(role.coordinationItemId),
      'targetEntityId': _safeId(role.targetEntityId),
      'messageId': _safeId(role.messageId),
      'beaconTitle': role.canReadBeaconContent
          ? _safeBeaconTitle(role.beaconTitle)
          : null,
      'inviteOrigin': _safeInviteOrigin(role.inviteOrigin),
      if (role.lapsedRequestTitle case final title?)
        'lapsedRequestTitle': _safeBeaconTitle(title) ?? '',
      'toStatus': _safeStatusName(role.toStatus),
      'fromStatus': _safeStatusName(role.fromStatus),
      'relatedBeaconId': _safeId(role.relatedBeaconId),
      'direction': _safeDirection(role.direction),
      'newEndAt': switch (role.deadlineDate) {
        final day? => calendarDateToWire(day),
        null => role.newEndAt?.toUtc().toIso8601String(),
      },
      'expiresAt': role.expiresAt?.toUtc().toIso8601String(),
    };
    for (final MapEntry(:key, :value) in values.entries) {
      if (value != null) {
        payload[key] = value;
      }
    }
    // #700: who did it, as their display name at write time, on the events
    // whose row names a person. The client prefers the live profile and
    // reads this before it falls back to parsing the English title.
    if (actorNamePayloadEventTypes.contains(eventType)) {
      final actorName = _safeActorName(actorDisplayName);
      if (actorName != null) payload['actorName'] = actorName;
    }
    if (role.relativeMinutes != null) {
      payload['relativeMinutes'] = role.relativeMinutes;
    }
    if (role.isBackupOffer != null) {
      payload['isBackupOffer'] = role.isBackupOffer;
    }
    if (role.accepted != null) {
      payload['accepted'] = role.accepted;
    }
    if (role.withUserId != null) {
      payload['withUserId'] = role.withUserId;
    }
    if (role.leftDiscussion != null) {
      payload['leftDiscussion'] = role.leftDiscussion;
    }
    if (role.nextStepMentionsActor != null) {
      payload['nextStepMentionsActor'] = role.nextStepMentionsActor;
    }
    // Always present, so a client can tell "this event carries no words" from
    // a receipt written before the field existed. Gated like the title: an
    // event about a Request the recipient cannot read shows none of its text.
    final contentReadable = role.canReadBeaconContent || role.beaconId == null;
    payload['excerpt'] = contentReadable
        ? _safeExcerpt(role.excerpt) ?? ''
        : '';
    // #516: why a helper withdrew, gated like the words — only a known key
    // (`kAllowedWithdrawReasonKeys`), never free text.
    final withdrawReason = role.withdrawReason?.trim();
    if (contentReadable && isAllowedWithdrawReason(withdrawReason)) {
      payload['withdrawReason'] = withdrawReason;
    }
    return payload;
  }

  String? _safeExcerpt(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed.length > 512 ? trimmed.substring(0, 512) : trimmed;
  }

  /// #700: the events whose receipt payload carries `actorName`.
  static const actorNamePayloadEventTypes = {
    AttentionEventType.helpOfferSubmitted,
    AttentionEventType.offerAccepted,
    AttentionEventType.authorInviteAccepted,
    AttentionEventType.authorInviteDeclined,
  };

  String? _safeActorName(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed.length > 256) {
      return null;
    }
    return trimmed;
  }

  String? _safeDirection(String? value) =>
      value == 'ancestor' || value == 'child' ? value : null;

  String? _safeStatusName(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null) return null;
    return BeaconStatus.values.any((s) => s.name == trimmed) ? trimmed : null;
  }

  String? _safeId(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed.length > 256) {
      return null;
    }
    return trimmed;
  }

  String? _safeBeaconTitle(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed.length > 512) {
      return null;
    }
    return trimmed;
  }

  String? _safeInviteOrigin(String? value) {
    final trimmed = value?.trim();
    if (trimmed == 'new_account' || trimmed == 'existing_account') {
      return trimmed;
    }
    return null;
  }
}
