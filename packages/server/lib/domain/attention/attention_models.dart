import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:tentura_server/domain/entity/forward_helped_content.dart';
import 'package:tentura_server/domain/entity/forward_removal.dart';

import 'package:tentura_server/domain/entity/help_path_node.dart';

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';

part 'attention_models.freezed.dart';

const kRequestForwardLapsedPresentationKey = 'request_forward_lapsed';
const kRequestForwardOfferedPresentationKey = 'request_forward_offered';

/// A statement about the recipient that waits for their approval.
const kStatementReviewPresentationKey = 'statement_review_requested';

/// The private note a subject returned to the author with their decision.
const kStatementResponsePresentationKey = 'statement_response';

/// Invites a participant of a finalized Request to write about the others.
const kFeedbackPromptPresentationKey = 'feedback_prompt';

/// Machine-checkable lifecycle for entries in `updates-event-contract.json`
/// `eventClassifications` (schema ≥ 3).
enum AttentionEventCatalogStatus {
  supported,
  deliberatelySilent,
  retired,
}

/// Runtime guard paired with exhaustive switches in [AttentionPolicy].
abstract final class AttentionEventTypeCatalog {
  AttentionEventTypeCatalog._();

  static const int contractSchemaVersion = 6;

  static void assertDeclared(AttentionEventType eventType) {
    switch (eventType) {
      case AttentionEventType.relayReceived:
      case AttentionEventType.helpOfferSubmitted:
      case AttentionEventType.offerAccepted:
      case AttentionEventType.offerDeclined:
      case AttentionEventType.offerRemoved:
      case AttentionEventType.roomMessagePosted:
      case AttentionEventType.requestStatusChanged:
      case AttentionEventType.beaconHierarchyStatusChanged:
      case AttentionEventType.obligationEnded:
      case AttentionEventType.mutualConnectionFormed:
      case AttentionEventType.inviteAccepted:
      case AttentionEventType.needsMe:
      case AttentionEventType.blockerOpened:
      case AttentionEventType.blockerResolved:
      case AttentionEventType.promiseMade:
      case AttentionEventType.promiseWithdrawn:
      case AttentionEventType.coordinationChanged:
      case AttentionEventType.staleReminder:
      case AttentionEventType.commitmentAccepted:
      case AttentionEventType.commitmentResolved:
      case AttentionEventType.commitmentCancelled:
      case AttentionEventType.commitmentRedirected:
      case AttentionEventType.commitmentReleased:
      case AttentionEventType.deadlineChanged:
      case AttentionEventType.deadlineReminder:
      case AttentionEventType.closureOpened:
      case AttentionEventType.closureDraftReminder:
      case AttentionEventType.closureFinalized:
      case AttentionEventType.closureCancelled:
      case AttentionEventType.requestStale:
      case AttentionEventType.postFirstResponse:
      case AttentionEventType.postExpiringSoon:
      case AttentionEventType.postRequestCreated:
      case AttentionEventType.batonAsked:
      case AttentionEventType.batonTaken:
      case AttentionEventType.batonAllAnswered:
      case AttentionEventType.batonPartnerAsked:
      case AttentionEventType.batonPartnerAnswered:
      case AttentionEventType.authorInviteReceived:
      case AttentionEventType.authorInviteAccepted:
      case AttentionEventType.authorInviteDeclined:
      case AttentionEventType.planStepDue:
      case AttentionEventType.planStepTurn:
      case AttentionEventType.planChangePending:
      case AttentionEventType.planStepReminder:
      case AttentionEventType.planStepOverdue:
      case AttentionEventType.planStepLate:
      case AttentionEventType.planCantMake:
      case AttentionEventType.planStepUnassigned:
      case AttentionEventType.planEdited:
      case AttentionEventType.planStepDone:
      case AttentionEventType.helpWithdrawn:
      case AttentionEventType.forwardHelped:
      case AttentionEventType.forwardDeclined:
        return;
    }
  }
}

enum AttentionEventType {
  relayReceived,
  helpOfferSubmitted,
  offerAccepted,
  offerDeclined,
  offerRemoved,
  roomMessagePosted,
  requestStatusChanged,
  beaconHierarchyStatusChanged,

  /// U07b2 / §5 "nothing disappears unexplained": an obligation that ended by
  /// expiry or by someone else's cancellation, never by the person's own act.
  obligationEnded,
  mutualConnectionFormed,
  inviteAccepted,
  needsMe,
  blockerOpened,
  blockerResolved,
  promiseMade,
  promiseWithdrawn,
  coordinationChanged,
  staleReminder,
  commitmentAccepted,
  commitmentResolved,
  commitmentCancelled,
  commitmentRedirected,
  commitmentReleased,
  deadlineChanged,
  deadlineReminder,

  /// A17 closure receipts (Arch §9). `requestStale` is the author's weekly
  /// "this request went quiet" notice, distinct from the coordination-item
  /// [staleReminder].
  closureOpened,
  closureDraftReminder,
  closureFinalized,
  closureCancelled,
  requestStale,

  /// A non-author member's first message or reaction in a Post room, told to
  /// the Post author once per member.
  postFirstResponse,

  /// The author-only notice a few hours before a Post expires.
  postExpiringSoon,

  /// Records the new Request for the Post member who created it.
  postRequestCreated,

  /// «Who'll take it?» (baton) — plan §2.2/B3
  /// (`docs/plans/baton-who-takes-it-plan.md`). All three are
  /// `requiresAction = false` (D5: availability, not responsibility).
  batonAsked,
  batonTaken,
  batonAllAnswered,

  /// «Take it on together» — `docs/plans/baton-together-plan.md` §2.6.
  batonPartnerAsked,
  batonPartnerAnswered,

  /// Post→Request budding (Arch §5.6, plan C2). The author of a Request
  /// budded from a Post asks a Post member to help; the invitee answers.
  /// All three are optional updates (`requiresAction = false`). Only
  /// [authorInviteReceived] may push; ending an invitation clears it through
  /// `AttentionSystemSettlementPort.clearAuthorInviteReceived`.
  authorInviteReceived,
  authorInviteAccepted,
  authorInviteDeclined,

  /// Request plan («либретто», #220) — `plan-implementation.md` §4.6.
  ///
  /// Obligations of a step's assignee (`requiresAction`): the step started
  /// ([planStepDue]), an untimed step became theirs because the previous one
  /// was ticked ([planStepTurn]), or the plan changed their step and waits
  /// for «Понятно» ([planChangePending]). Never in For You (D12).
  planStepDue,
  planStepTurn,
  planChangePending,

  /// Optional nudges to the assignee: 15 minutes before start, once overdue.
  planStepReminder,
  planStepOverdue,

  /// Optional notices to the Request author.
  planStepLate,
  planCantMake,
  planStepUnassigned,

  /// Ambient plan hum for the rest of the room (never pushed).
  planEdited,
  planStepDone,

  /// Who-did-what (#516, `docs/features/request-change-events.md`): a helper
  /// withdrew their offer or left the discussion. An optional update for the
  /// author and stewards, carrying the reason key, the helper's note and
  /// whether the next step names them. Replaces the legacy
  /// [promiseWithdrawn] use for help offers; it is what explains the
  /// author's superseded `helpOfferSubmitted` obligation (§5).
  helpWithdrawn,

  /// Who-did-what (#486): a recipient answered a forwarded Request with
  /// «Can't help». An optional update for the author only; the recipient's
  /// note rides on that receipt and nowhere public (never the room).
  forwardDeclined,

  /// Gratitude to the forwarders on an accepted helper's canonical path.
  forwardHelped,
}

extension AttentionEventTypeScope on AttentionEventType {
  bool get isBeaconScoped => switch (this) {
    AttentionEventType.mutualConnectionFormed ||
    AttentionEventType.inviteAccepted => false,
    _ => true,
  };
}

AttentionEventType attentionEventTypeFromWireName(String value) =>
    AttentionEventType.values.firstWhere((event) => event.name == value);

enum AttentionRecipientReason {
  targetOfAsk,
  authorOfBeacon,
  activeParticipant,
  affectedParticipant,
  roomModeratorOrSteward,
  admittedRoomMember,
  forwardRecipient,
  pathForwarder,
  inboxStanceHolder,
  directedChatTarget,
  reciprocalCounterpart,
  inviter,

  /// The author of a Post, hearing about a member's first response.
  postAuthor,

  /// A person asked to help on a baton («Who'll take it?»).
  batonCandidate,

  /// A person the baton author invited to take it on together.
  batonPartner,

  /// The person a baton's author selected.
  batonTaker,

  /// The baton's author, told that everyone answered.
  batonAuthor,

  /// A person the Request author invited to help (budding, plan C2).
  authorInvitee,

  /// The person who sent an author invitation, told the invitee's answer.
  authorInviter,

  /// The assignee of a Request plan step.
  planStepAssignee,
}

extension AttentionRecipientReasonScope on AttentionRecipientReason {
  /// Whether this event-time reason proves a relationship to the Beacon.
  ///
  /// Presentation projections may use that relationship to show the Beacon on
  /// a surface, but surface membership itself is never a domain input here.
  bool get isBeaconRelationship => switch (this) {
    AttentionRecipientReason.reciprocalCounterpart ||
    AttentionRecipientReason.inviter => false,
    _ => true,
  };
}

enum AttentionSuppressionClass { mandatory, standard, noisy }

/// U11 / D16 — *where* a receipt is allowed to speak, as opposed to how loudly.
///
/// "Timeline-only is a placement policy, not a third actionable class": a
/// `timelineOnly` receipt is still an ordinary optional receipt — it is
/// visible, authorized and recoverable exactly like any other — but it is
/// excluded from every **primary-surface** indicator: no dot, no count, and
/// no effect on the position of the Request it belongs to.
///
/// This is the producer half of R7. Hierarchy lifecycle notices propagated to
/// an ancestor Request exist so the ancestor's log stays complete; they must
/// never make the ancestor *ask* for attention, because the thing that
/// happened belongs to the child's own attention object.
enum AttentionPlacement { primary, timelineOnly }

extension AttentionPlacementWireName on AttentionPlacement {
  /// The literal stored in `notification_outbox.placement` and declared as
  /// `placement` in `docs/contracts/updates-event-contract.json`.
  String get wireName => switch (this) {
    AttentionPlacement.primary => 'primary',
    AttentionPlacement.timelineOnly => 'timeline_only',
  };
}

enum AttentionAccessPolicy {
  legacy,
  beaconContent,
  beaconTombstone,
  recipientSafe,
  profile,
}

extension AttentionAccessPolicyWireName on AttentionAccessPolicy {
  String get wireName => switch (this) {
    AttentionAccessPolicy.legacy => 'legacy',
    AttentionAccessPolicy.beaconContent => 'beacon_content',
    AttentionAccessPolicy.beaconTombstone => 'beacon_tombstone',
    AttentionAccessPolicy.recipientSafe => 'recipient_safe',
    AttentionAccessPolicy.profile => 'profile',
  };
}

AttentionAccessPolicy attentionAccessPolicyFromWireName(String value) =>
    AttentionAccessPolicy.values.firstWhere(
      (policy) => policy.wireName == value,
    );

enum AttentionPreferenceClass { coordinationChurn, requestProgress }

extension AttentionPreferenceClassWireName on AttentionPreferenceClass {
  String get wireName => switch (this) {
    AttentionPreferenceClass.coordinationChurn => 'coordination_churn',
    AttentionPreferenceClass.requestProgress => 'request_progress',
  };
}

enum AttentionDestinationKind {
  beacon,
  beaconPeopleOffer,
  beaconRoom,
  beaconRoomMessage,
  review,
  profile,
  safeTerminal,
}

extension AttentionDestinationKindWireName on AttentionDestinationKind {
  String get wireName => switch (this) {
    AttentionDestinationKind.beacon => 'beacon',
    AttentionDestinationKind.beaconPeopleOffer => 'beacon_people_offer',
    AttentionDestinationKind.beaconRoom => 'beacon_room',
    AttentionDestinationKind.beaconRoomMessage => 'beacon_room_message',
    AttentionDestinationKind.review => 'review',
    AttentionDestinationKind.profile => 'profile',
    AttentionDestinationKind.safeTerminal => 'safe_terminal',
  };
}

enum AttentionFeedView { all, unread, needsYou }

enum AttentionSurface { myWork, activity, fieldPersonLinks }

AttentionSurface attentionSurfaceFromWireName(String value) =>
    AttentionSurface.values.firstWhere((surface) => surface.name == value);

enum AttentionItemKind { receipt, forward, watchingDigest, requestActivity }

AttentionItemKind attentionItemKindFromWireName(String value) =>
    AttentionItemKind.values.firstWhere(
      (kind) => kind.name == value,
      orElse: () => AttentionItemKind.receipt,
    );

/// Newest-first preview size embedded on grouped Activity rows (regular/expanded
/// visible cap). Compact UI shows the first of these.
const kActivityEventPreviewCap = 3;

/// #189 rev 2 — how many *personal* events a For You card preview carries.
///
/// The card groups them per sender into its «вам» zone and names the senders
/// it has no room for, so it needs every uncleared personal event rather
/// than the newest three overall — which let one chatty sender push a status
/// change, or a second sender, out of sight.
const kActivityPersonalPreviewCap = 20;

enum AttentionSettlementKind {
  resolved,
  dismissed,
  superseded,
  legacyArchived,
  expired,
}

extension AttentionSettlementKindWireName on AttentionSettlementKind {
  String get wireName => switch (this) {
    AttentionSettlementKind.resolved => 'resolved',
    AttentionSettlementKind.dismissed => 'dismissed',
    AttentionSettlementKind.superseded => 'superseded',
    AttentionSettlementKind.legacyArchived => 'legacy_archived',
    AttentionSettlementKind.expired => 'expired',
  };
}

AttentionSettlementKind attentionSettlementKindFromWireName(String value) =>
    AttentionSettlementKind.values.firstWhere(
      (kind) => kind.wireName == value,
    );

abstract final class AttentionCollapseKey {
  static String none(String sourceEventKey) =>
      'v1|none|${Uri.encodeComponent(sourceEventKey)}';

  static String family(String family, Iterable<String> subjects) =>
      'v1|${Uri.encodeComponent(family)}|'
      '${subjects.map(Uri.encodeComponent).join('|')}';
}

@freezed
abstract class ForwardHelpedDetails with _$ForwardHelpedDetails {
  const factory ForwardHelpedDetails({
    required String? authorId,
    required String? helperId,
    required List<HelpPathNode> path,
  }) = _ForwardHelpedDetails;

  const ForwardHelpedDetails._();

  Map<String, Object?> toPayload() => {
    'authorId': ?authorId,
    'helperId': ?helperId,
    'path': [
      for (final node in path)
        {
          'userId': node.userId,
          'displayName': node.displayName,
          'anonymousCount': node.anonymousCount,
        },
    ],
  };
}

@freezed
abstract class AttentionRecipientRoleFacts with _$AttentionRecipientRoleFacts {
  const factory AttentionRecipientRoleFacts({
    @Default(false) bool canReadBeaconContent,
    String? beaconId,
    String? coordinationItemId,
    String? targetEntityId,
    String? messageId,
    String? actorUserId,
    String? beaconTitle,

    /// Trust direction for presentation-key encoding: `up`, `down`, `noChange`.
    ///
    /// Mirrors receiver-facing trust tone naming. Null and unmapped values fall
    /// through to a neutral key.
    String? trustDirection,

    /// Wire literal `'new_account'` or `'existing_account'` on inviteAccepted.
    String? inviteOrigin,

    /// The title carried by a lapsed signup invitation. This snapshot is
    /// addressed to the two parties to the invitation and grants no access.
    String? lapsedRequestTitle,

    /// The user's own words the event carries — a message, a note, the text
    /// of an ask or promise — without the Request title or any boilerplate.
    ///
    /// `title`/`body` are push-notification copy and glue this onto the
    /// Request title and English labels; clients that render the event under
    /// a Request header read this instead (see `AttentionPolicy`).
    String? excerpt,

    /// [BeaconStatus] name the Request moved to, on status-change events.
    String? toStatus,

    /// Who-did-what facts (#516, `helpWithdrawn`): the withdraw reason key
    /// (one of `kAllowedWithdrawReasonKeys`), whether the helper was in the
    /// discussion (left) or only offered (withdrew the offer), and whether
    /// the next step named them when they left. Only the author and stewards
    /// receive that event.
    String? withdrawReason,
    bool? leftDiscussion,
    bool? nextStepMentionsActor,
    ForwardHelpedDetails? forwardHelped,

    /// Facts the notice renderer needs, stored in the receipt payload:
    /// the deadline a deadline notice is about, the status the Request left,
    /// the other Request of a hierarchy notice and its direction
    /// (`ancestor` | `child`), a Post's expiry, a plan step's offset in
    /// minutes, and whether an offer is a backup.
    DateTime? newEndAt,
    DateTime? deadlineDate,
    String? fromStatus,
    String? relatedBeaconId,
    String? direction,
    DateTime? expiresAt,
    int? relativeMinutes,
    bool? isBackupOffer,

    /// «Take it on together» (`batonPartnerAnswered`): whether the named
    /// person joined (`true`) or declined / withdrew (`false`).
    bool? accepted,

    /// «Take it on together» (`batonTaken`): the other member of the taken
    /// pair, shown to each of the two.
    String? withUserId,
  }) = _AttentionRecipientRoleFacts;
}

@freezed
abstract class AttentionDestination with _$AttentionDestination {
  const factory AttentionDestination({
    required AttentionDestinationKind kind,
    String? targetEntityId,
  }) = _AttentionDestination;
}

@freezed
abstract class AttentionReceiptProjection with _$AttentionReceiptProjection {
  const factory AttentionReceiptProjection({
    required NotificationCategory category,
    required AttentionSuppressionClass suppressionClass,
    required AttentionAccessPolicy accessPolicy,
    required AttentionDestination destination,
    required String presentationKey,
    required Map<String, Object?> presentationPayload,
    @Default(false) bool requiresAction,
    String? attentionThreadKey,
    AttentionPreferenceClass? inAppPreferenceClass,
  }) = _AttentionReceiptProjection;
}

@freezed
abstract class AttentionRecipientSnapshot with _$AttentionRecipientSnapshot {
  const factory AttentionRecipientSnapshot({
    required String recipientId,
    required Set<AttentionRecipientReason> reasons,
    required AttentionRecipientRoleFacts role,
    String? collapseKey,
    @Default(true) bool channelEligible,
  }) = _AttentionRecipientSnapshot;
}

@freezed
abstract class AttentionDispatchIntent with _$AttentionDispatchIntent {
  const factory AttentionDispatchIntent({
    required AttentionEventType eventType,
    required String sourceEventKey,
    required String? actorUserId,
    required NotificationPriority priority,
    required NotificationKind kind,
    required String title,
    required String body,
    required String actionUrl,
    required String collapseKey,
    required List<AttentionRecipientSnapshot> recipients,
    String? beaconId,
    String? coordinationItemId,
    String? targetEntityId,
    String? messageId,
    @Default(BeaconKind.request) BeaconKind beaconKind,

    /// The actor name [title] and [body] were built with, so a channel can
    /// rebuild the same copy in the reader's language (#367).
    String? actorDisplayName,
  }) = _AttentionDispatchIntent;
}

@freezed
abstract class AttentionChannelDecision with _$AttentionChannelDecision {
  const factory AttentionChannelDecision({
    required String receiptId,
    required String recipientId,
    required NotificationKind kind,
    required NotificationPriority priority,
    required String title,
    required String body,
    required String actionUrl,
    required String dedupKey,
    required String actorUserId,
    required String reason,
    required String presentationKey,
    required Map<String, Object?> presentationPayload,
    String? beaconId,
    String? coordinationItemId,
    @Default(BeaconKind.request) BeaconKind beaconKind,

    ForwardHelpedContent? forwardHelped,

    /// The actor name the stored copy was built with (#367).
    String? actorDisplayName,
  }) = _AttentionChannelDecision;
}

final class AttentionChannelDelivery {
  const AttentionChannelDelivery({required this.id, required this.decision});

  final String id;
  final AttentionChannelDecision decision;
}

@freezed
abstract class AttentionReceipt with _$AttentionReceipt {
  const factory AttentionReceipt({
    required String id,
    required String accountId,
    required NotificationCategory category,
    required NotificationKind kind,
    required NotificationPriority priority,
    required String title,
    required String body,
    required String actionUrl,
    required DateTime createdAt,
    required int collapsedCount,
    required AttentionSuppressionClass suppressionClass,
    required AttentionAccessPolicy accessPolicy,
    required Map<String, Object?> presentationPayload,
    String? beaconId,
    String? coordinationItemId,
    String? actorUserId,
    DateTime? seenAt,
    String? sourceEventKey,
    AttentionDestinationKind? destinationKind,
    String? targetEntityId,
    String? presentationKey,
    AttentionPreferenceClass? inAppPreferenceClass,
    @Default(false) bool requiresAction,
    String? attentionThreadKey,
    AttentionSettlementKind? settlementKind,
    DateTime? settledAt,
    String? settledByUserId,
    String? settledByOccurrenceId,

    /// U06b debt, paid in U10b: when the optional axis was cleared, and why.
    ///
    /// `null` means still active. The pair is written together (m0178 CHECK),
    /// so a non-null [clearedAt] always carries a [clearReason].
    DateTime? clearedAt,
    String? clearReason,

    /// Lifecycle eligibility projected by History, independent of clearing,
    /// settlement and placement. Null on other attention projections.
    bool? historyLifecycleEligible,
    required AttentionSurface surface,
    @Default(AttentionItemKind.receipt) AttentionItemKind itemKind,
    String? forwardOutcome,
    int? forwardCount,
    int? digestCount,

    /// Total represented Activity child events (grouped rows only).
    int? eventTotal,

    /// Unseen count among represented Activity children (grouped rows only).
    int? eventUnseenCount,

    /// Newest-first preview of child events (cap [kActivityEventPreviewCap]).
    @Default(<AttentionReceipt>[]) List<AttentionReceipt> eventsPreview,

    /// U10d — forward provenance for a grouped `beacon:` row (§0.1a).
    ///
    /// The **verbatim** `inbox_provenance_data` JSON document: `senders[]` of
    /// `{id, displayName, imageId, notePreview, reasonSlugs[], mr}`,
    /// `totalDistinctSenders` and `strongestNotePreview`. Carried as text and
    /// not re-modelled on purpose — the card spec forbids a second provenance
    /// DTO, so `InboxProvenance.parse` keeps working unchanged.
    ///
    /// `null` on anything that is not a grouped row, and on a grouped row the
    /// viewer may not read the content of. Senders the viewer is blocked from
    /// are absent from the list *and* from the count.
    String? provenanceJson,

    /// U10d — the header's Request identity (§0.1a `beacon.{…}`).
    ///
    /// All four are gated on the same content wall as [title]: `null` when the
    /// row is rendered as a tombstone.
    String? beaconAuthorId,
    String? beaconAuthorName,
    String? beaconAuthorImageId,
    String? beaconImageId,
    DateTime? beaconEndAt,

    /// The Request's title, so a feed row can say which Request it is about
    /// ("Status: in review" on its own does not).
    ///
    /// Set on every row with a [beaconId], on every surface, behind the same
    /// content wall as [title] (`beacon_can_read_content`): `null` when the
    /// viewer may not read the Request.
    String? beaconTitle,

    /// The linked Request's current title for a hierarchy notice
    /// (`presentationPayload.relatedBeaconId`), behind the same content wall
    /// as [beaconTitle] checked on that Request itself: `null` when there is
    /// no linked Request or the viewer may not read it.
    String? relatedBeaconTitle,

    /// U10d — whether the action row may offer «Переслать» (§4, §6.3).
    ///
    /// The live gate, not a constant: `BeaconStatus.allowsForward` (the
    /// open family) AND the viewer being allowed to read the Request at all.
    /// `null` on non-grouped rows.
    bool? allowsForward,

    /// `beacon.kind` of the row's beacon; `null` when the row has none.
    BeaconKind? beaconKind,

    /// A Post's root message cut at 140 characters (a Post has no title).
    ///
    /// `null` on a Request, on a Post without a root message, and when the
    /// viewer may not read the beacon.
    String? postRootExcerpt,

    /// Id of the first image attached to a Post's root message, by position.
    String? postRootImageId,
  }) = _AttentionReceipt;

  const AttentionReceipt._();

  /// The read axis (D02). Kept for History; no indicator reads it since U10b.
  bool get isUnread => seenAt == null;

  /// The optional axis (D02) — the Dart half of
  /// `AttentionDismissibleSql.activeOptional`.
  bool get isActiveOptional => !requiresAction && clearedAt == null;

  bool get isLiveObligation => requiresAction && settlementKind == null;

  /// What an indicator describes (D09, §6): uncleared optional or live
  /// obligation. Mirrors `AttentionDismissibleSql.activeAttention`.
  bool get isActiveAttention => isActiveOptional || isLiveObligation;
}

/// U10c — the current sort-key generation (D08: *version the cursor when
/// changing sort keys*).
///
/// Bumped from 1 when the pinned zone and the grouped feed stopped ordering
/// by `GREATEST(latest_forward_at, max child created_at)` and started
/// ordering by the position key. A cursor minted under the old keys names a
/// point on a line that no longer exists: keyset pagination resumed from it
/// would skip or repeat whole stretches of the list, silently. It is rejected
/// at the wire boundary instead, which costs the reader one head refetch and
/// no correctness.
const kAttentionCursorVersion = 2;

@freezed
abstract class AttentionCursor with _$AttentionCursor {
  const factory AttentionCursor({
    required DateTime createdAt,
    required String id,
    @Default(kAttentionCursorVersion) int version,
  }) = _AttentionCursor;
}

@freezed
abstract class AttentionSummary with _$AttentionSummary {
  const factory AttentionSummary({
    required int unreadTotal,
    @Default(0) int needsYouTotal,
  }) = _AttentionSummary;
}

@freezed
abstract class AttentionPage with _$AttentionPage {
  const factory AttentionPage({
    required List<AttentionReceipt> items,
    AttentionCursor? nextCursor,
  }) = _AttentionPage;
}

@freezed
abstract class AttentionFeed with _$AttentionFeed {
  const factory AttentionFeed({
    required AttentionSummary summary,
    required AttentionPage page,
  }) = _AttentionFeed;
}

@freezed
abstract class AttentionSurfaceSummary with _$AttentionSurfaceSummary {
  const factory AttentionSurfaceSummary({
    /// Account-wide History totals, independent of the navigation indicators.
    @Default(AttentionSummary(unreadTotal: 0)) AttentionSummary historySummary,

    /// §6 `my desk.count` — the sum of `request.count` over owned Requests:
    /// live obligations on the myWork surface.
    ///
    /// U18c retired `activityUnreadTotal`, `myWorkUnreadTotal` and
    /// `needsYouTotal`, which fused the dot and the number into one total and
    /// carried a name ("unread") that named the read axis while meaning
    /// active attention. Two defects came out of that name; §6's four rules
    /// remain independent of History's account-wide totals.
    ///
    /// Independent of [myDeskDot] (D09): a Request with both contributes to
    /// both, and neither is derived from the other.
    @Default(0) int myDeskCount,

    /// §6 `my desk.dot` — any owned Request has at least one uncleared
    /// optional event or uncleared outcome. A live obligation is deliberately
    /// **not** a term: it is the number beside the dot, and D09 keeps the two
    /// independent.
    @Default(false) bool myDeskDot,

    /// §6 `for you.dot` — any dismissible attention (Set R ∪ Set O), pending
    /// forward (the `eligible_pinned` zone) or pending prompt.
    ///
    /// There is no `forYouCount`, and there must not be one: §6 says
    /// `for you.count = never`, and a field nobody can read is how that stays
    /// true structurally rather than by convention.
    @Default(false) bool forYouDot,

    /// U16c-1 — is there anything for *Dismiss all* to clear?
    ///
    /// The enablement rule for the For You header control. Composed from the
    /// two sets the sweep itself captures, so the button is enabled exactly
    /// when tapping it would change something. Deliberately not [forYouDot]:
    /// that includes the pinned decision zone, which owner decision A keeps
    /// out of the sweep.
    @Default(false) bool forYouSweepEligible,

    /// [forYouSweepEligible] without the outcome rows: would a sweep that
    /// leaves outcomes alone (History *Read all*) clear anything?
    @Default(false) bool forYouReceiptSweepEligible,
  }) = _AttentionSurfaceSummary;
}

@freezed
abstract class MyWorkBeaconAttention with _$MyWorkBeaconAttention {
  const factory MyWorkBeaconAttention({
    required String beaconId,
    required int unseenCount,
    AttentionReceipt? latestUnseen,
    required List<AttentionReceipt> liveObligations,

    /// U10c — `Needs you` ordering (D08 #1): the newest live obligation on
    /// this Request. `null` when it has none, which sorts it below every
    /// Request that does.
    DateTime? needsYouAt,

    /// U10c — the stable tie-break behind [needsYouAt]: when this Request
    /// first entered the viewer's attention. Replaces the incidental
    /// `Beacon.updatedAt` the desk used to fall back on.
    DateTime? firstEntryAt,
  }) = _MyWorkBeaconAttention;
}

@freezed
abstract class ActivityBeaconAttention with _$ActivityBeaconAttention {
  const factory ActivityBeaconAttention({
    required String beaconId,
    required int eventTotal,
    required int unseenCount,
    required DateTime latestAt,
    required List<AttentionReceipt> events,
    AttentionCursor? nextCursor,
  }) = _ActivityBeaconAttention;
}

@freezed
abstract class ActivityOfferPage with _$ActivityOfferPage {
  const factory ActivityOfferPage({
    required List<ActivityOfferSortRow> items,
    required int totalCount,
    AttentionCursor? nextCursor,
  }) = _ActivityOfferPage;
}

@freezed
abstract class ActivityQuietForwardPage with _$ActivityQuietForwardPage {
  const factory ActivityQuietForwardPage({
    required List<ActivityQuietForward> items,
    required int totalCount,
    AttentionCursor? nextCursor,
  }) = _ActivityQuietForwardPage;
}

/// A Request or Post that reached the viewer by quiet forwards alone.
@freezed
abstract class ActivityQuietForward with _$ActivityQuietForward {
  const factory ActivityQuietForward({
    required String beaconId,
    required BeaconKind kind,

    /// When it first reached the viewer; later forwards do not move it.
    required DateTime listPositionAt,
    required List<ForwardRemovalPerson> senders,
    required int totalDistinctSenders,
  }) = _ActivityQuietForward;
}

/// Server-ordered «For you» row. Client hydrates InboxItem details separately.
@freezed
abstract class ActivityOfferSortRow with _$ActivityOfferSortRow {
  const factory ActivityOfferSortRow({
    required String beaconId,

    /// U10c — the **position** key: when this Request entered the pinned
    /// zone. Only an explicit state change moves it (D08); an optional event
    /// arriving, being cleared or being swept does not.
    required DateTime listPositionAt,

    /// U10c — the **latest-event** key: how fresh the card's noise is.
    /// Rendered, never ordered by.
    required DateTime effectiveActivityAt,
    required DateTime latestForwardAt,
    required bool unseen,
    required int eventTotal,
    required int eventUnseenCount,
    @Default(<AttentionReceipt>[]) List<AttentionReceipt> eventsPreview,

    /// Plan C6 — the viewer's pending author invite on this Request, when
    /// there is one: the row is then the invite card, and the invite's
    /// `authorInviteReceived` receipt is folded into it rather than shown as
    /// one of its events.
    String? inviteId,

    /// #725 — the viewer's latest author invite to this Request was declined
    /// («Can't make it»): the Request is back in the zone (restored, or
    /// forwarded again) as the plain card, whose «Can't help» route then keeps
    /// the invitation's words, as the Activity row's `declinedInvite` does.
    @Default(false) bool declinedInvite,
  }) = _ActivityOfferSortRow;
}
