import 'package:graphql_schema2/graphql_schema2.dart';

import 'package:tentura_server/domain/entity/fact_copy_outcome.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';

import 'agent_grant_fields.dart';
import 'input/_input_types.dart';

final gqlTypeConstellationTrustChainPerson =
    GraphQLObjectType('ConstellationTrustChainPerson', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
      ]);

/// One row of `phantomCreateBatch`. Registered so a client document that
/// declares `$rows: [v2_PhantomImportContactInput!]!` resolves.
final gqlInputPhantomImportContact = GraphQLInputObjectType(
  'PhantomImportContactInput',
  inputFields: [
    GraphQLInputObjectField('name', graphQLString.nonNullable()),
    for (final name in ['emails', 'phones', 'tagIds'])
      GraphQLInputObjectField(
        name,
        GraphQLListType(graphQLString.nonNullable()),
      ),
    GraphQLInputObjectField('emoji', graphQLString),
    GraphQLInputObjectField('note', graphQLString),
  ],
);

List<GraphQLType<dynamic, dynamic>> get customTypes => [
  gqlInputAgentGrantPolicy,
  gqlInputPhantomImportContact,
  gqlTypePersonListMeta,
  gqlTypeFieldHiddenItem,
  gqlTypePersonFieldItemsPage,
  gqlTypePersonFieldItem,
  gqlTypePersonFieldCounts,
  gqlTypeFieldSearchResult,
  gqlTypeFieldSearchPerson,
  gqlTypeFieldSearchQuote,
  gqlTypeFieldSearchHighlight,
  gqlTypeFieldSearchRequest,
  gqlTypeFieldSearchPost,
  gqlTypeForwardSuggestions,
  InputFieldCoordinates.type,
  InputFieldUpload.type,
  gqlTypeAuthResponse,
  gqlTypeInvitation,
  gqlTypeInviteGenealogy,
  gqlTypeInviteGenealogyChildrenPage,
  gqlTypeInviteGenealogyChildCount,
  gqlTypeInviteGenealogyNode,
  gqlTypeInviteGenealogyEdge,
  gqlTypeProfile,
  gqlTypeBeacon,
  gqlTypeBeaconImageAdded,
  gqlTypeBeaconImageStaged,
  gqlTypeMyForwardRecipient,
  gqlTypeBeaconInvolvement,
  gqlTypeForwardDeliveryResult,
  gqlTypeForwardRemovalPerson,
  gqlTypeForwardRemoval,
  gqlTypeActivityQuietForward,
  gqlTypeActivityQuietForwardPage,
  gqlTypeQuietOffer,
  gqlTypeActiveQuiet,
  gqlTypeQuietForwards,
  gqlTypeQuietOfferAcceptance,
  gqlTypeQuietForwardsChange,
  gqlTypeQuietSenderChange,
  gqlTypeForwardGraphEdge,
  gqlEnumForwardRecipientOfferStatus,
  gqlTypeForwardGraphResult,
  gqlTypeHelpPathNode,
  gqlTypeForwardCandidateConnectionNode,
  gqlTypeForwardCandidateContext,
  gqlTypeConstellationPeer,
  gqlTypeConstellationTrustChainPerson,
  gqlTypeConstellationEdge,
  gqlTypeConstellationAdmittedHelpers,
  gqlTypeConstellationRequest,
  gqlTypeConstellationActivity,
  gqlTypeConstellationActivityEvent,
  gqlTypeConstellationFieldEvent,
  gqlTypeConstellationFieldEvents,
  gqlTypeDashboardEventSnapshot,
  gqlTypeDashboardFriendsPage,
  gqlTypeDashboardFriend,
  gqlTypeDashboardFriendRequestsPage,
  gqlTypeDashboardFriendRequest,
  gqlTypeDashboardResultsPage,
  gqlTypeDashboardResult,
  gqlTypeDashboardResultHelpers,
  gqlTypeDashboardHelpersPage,
  gqlTypeDashboardReadResult,
  gqlEnumConstellationMemberWebState,
  gqlTypeConstellationPost,
  gqlTypeConstellationMemberWeb,
  gqlEnumConstellationProjection,
  gqlEnumConstellationAnchorTargetKind,
  gqlTypeConstellationAnchor,
  gqlTypeConstellationAnchorProjection,
  gqlEnumConstellationAnchorOpKind,
  gqlEnumConstellationAnchorOpStatus,
  gqlInputConstellationAnchorPosition,
  gqlInputConstellationAnchorOp,
  gqlTypeConstellationAnchorOpResult,
  gqlTypeConstellationAnchorsApplyResult,
  gqlTypeConstellationLinkHint,
  gqlTypeConstellationPhantom,
  gqlTypePhantomRemovalRequest,
  gqlTypeConstellationPhantomVisibleOwner,
  gqlTypeConstellationPhantomAttribution,
  gqlTypeConstellationForeignPhantom,
  gqlTypeConstellationField,
  gqlTypeMutualScore,
  gqlTypeImagePublic,
  gqlTypeUserPresence,
  gqlTypeUserPublic,
  gqlEnumForwardReachKind,
  gqlTypeForwardReach,
  gqlTypeForwardReachVoucher,
  gqlTypeUserContact,
  gqlTypePersonNoteSection,
  gqlTypePersonNoteSubject,
  gqlTypeBlockIntent,
  gqlTypeBlockPreview,
  gqlTypeBeaconCancelResult,
  gqlTypeCoordinationStatusResult,
  gqlTypeBeaconDisplayStatus,
  gqlTypeHelpOfferWithCoordinationRow,
  gqlTypeRoomMessageCreatePayload,
  gqlTypePostPublishResult,
  _gqlTypePhantomHandoverLink,
  gqlTypePostSummary,
  gqlTypePostParticipantPreview,
  gqlTypeRoomMessageQuotedFact,
  gqlTypeRoomMessageRow,
  gqlTypeBeaconRoomStateRow,
  gqlTypeBeaconParticipantRow,
  gqlTypeParticipantBroughtBy,
  gqlTypeRoomReadWatermark,
  gqlTypeBeaconUpdateReader,
  gqlTypeBeaconFactCardRow,
  gqlTypeBeaconFactCardOriginResult,
  gqlTypeBeaconFactCardSavedRow,
  gqlTypeBeaconFactCardSearchRow,
  gqlTypeBeaconFactCopyDestinationRow,
  gqlTypeBeaconFactHistoryEntryRow,
  gqlTypeBeaconFactCardRevisionsPage,
  gqlEnumBeaconFactCardCopyOutcome,
  gqlTypeBeaconFactCardCopyResult,
  gqlTypeBeaconActivityEventRow,
  gqlTypeInboxRoomContextRow,
  gqlTypeBeaconRoomSeenResult,
  gqlTypeBeaconPeopleSeenResult,
  gqlTypeBeaconUpdateSeenResult,
  gqlTypeOfferAcceptedDismissals,
  gqlTypePersonFriendContext,
  gqlTypePersonSharedContext,
  gqlTypeInviteSeedPromptState,
  gqlTypeCoordinationItemRow,
  gqlTypeCoordinationResponsibilityBatchRow,
  gqlTypeBeaconItemsSeenResult,
  gqlTypeMyWorkLastActivityEventRow,
  gqlTypeThreadMessagePreview,
  gqlTypeBeaconThreadRow,
  gqlTypeBeaconLineageSuggestion,
  gqlTypeBeaconLineageForwardSuggestions,
  gqlTypeBeaconHierarchyCapabilities,
  gqlTypeBeaconHierarchyOwnerSummary,
  gqlTypeBeaconHierarchySummary,
  gqlTypeBeaconHierarchyPage,
  gqlTypeBeaconParentReference,
  gqlTypeBeaconPromotionSource,
  gqlTypeBeaconChildCreateResult,
  gqlTypeNotificationPreferences,
  gqlTypeFcmTestSendResult,
  gqlTypeEmailTestSendResult,
  gqlTypeUserRecalculateBookkeepingResult,
  gqlTypeAttentionReceipt,
  gqlEnumClosureOutcome,
  gqlEnumClosureBand,
  gqlEnumClosureDraftFlag,
  gqlEnumClosureRole,
  gqlInputClosureSplitEntry,
  gqlInputRoomBatonCandidate,
  gqlInputPlanStepTime,
  gqlTypeClosureMember,
  gqlTypeClosureOutcomeEntry,
  gqlTypeClosureSplitEntry,
  gqlTypeClosureState,
  gqlTypeClosureResult,
  gqlTypeClosureToggleResult,
  gqlEnumPostBudInviteOutcome,
  gqlInputPostBudInvitee,
  gqlTypePostBudInviteeResult,
  gqlTypePostBudResult,
  gqlTypePostBudInviteCandidate,
  gqlEnumAuthorInviteStatus,
  gqlTypeAuthorInviteCreateResult,
  gqlTypeAuthorInviteResult,
  gqlTypePendingAuthorInvite,
  gqlTypeBeaconAuthorInvite,
  gqlTypeConstellationLayoutSnapshot,
  gqlTypeConstellationTagMagnet,
  gqlTypePersonTag,
  gqlTypePersonTagSnapshot,
  gqlTypePersonTagSnapshotMember,
  gqlInputPersonTag,
  gqlInputPersonTagSnapshot,
  gqlInputPersonTagSnapshotMember,
  gqlInputPersonTagMemberOp,
  gqlTypePersonTagMembers,
  gqlTypePersonTagInherited,
  gqlTypePersonTagsOf,
  gqlTypePersonAutoTag,
  gqlTypePersonAutoTagOf,
  gqlTypePersonTagSuggestionState,
];

final gqlTypeFieldHiddenItem = GraphQLObjectType('FieldHiddenItem', null)
  ..fields.addAll([
    field('targetKind', graphQLInt.nonNullable()),
    field('targetId', graphQLString.nonNullable()),
    field('title', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('authorName', graphQLString),
    field('hiddenAt', graphQLString.nonNullable()),
    field('expiresAt', graphQLString),
  ]);

/// Account notification preferences (channel × category matrix + controls).
final gqlTypeNotificationPreferences =
    GraphQLObjectType('NotificationPreferences', null)
      ..fields.addAll([
        field('accountId', graphQLString.nonNullable()),
        field(
          'pushCategories',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'emailCategories',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'mutedInAppEventClasses',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('quietHoursStart', graphQLInt),
        field('quietHoursEnd', graphQLInt),
        field('tzOffsetMinutes', graphQLInt.nonNullable()),
        field('emailDigest', graphQLString.nonNullable()),
        field('statementReviewDigest', graphQLBoolean.nonNullable()),
        field('snoozeUntil', graphQLString),
        field('lockScreenSafe', graphQLBoolean.nonNullable()),
        field('locale', graphQLString.nonNullable()),
      ]);

final GraphQLObjectType gqlTypeAttentionReceipt = () {
  final type = GraphQLObjectType('AttentionReceipt', null);
  type.fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('category', graphQLString.nonNullable()),
    field('kind', graphQLString.nonNullable()),
    field('priority', graphQLString.nonNullable()),
    field('title', graphQLString.nonNullable()),
    field('body', graphQLString.nonNullable()),
    field('actionUrl', graphQLString.nonNullable()),
    field('createdAt', graphQLString.nonNullable()),
    field('seenAt', graphQLString),
    field('collapsedCount', graphQLInt.nonNullable()),
    field('beaconId', graphQLString),
    field('coordinationItemId', graphQLString),
    field('actorUserId', graphQLString),
    field('sourceEventKey', graphQLString),
    field('destinationKind', graphQLString),
    field('targetEntityId', graphQLString),
    field('presentationKey', graphQLString),
    field('presentationPayloadJson', graphQLString.nonNullable()),
    field('inAppPreferenceClass', graphQLString),
    field('requiresAction', graphQLBoolean.nonNullable()),
    field('attentionThreadKey', graphQLString),
    field('settlementKind', graphQLString),
    field('settledAt', graphQLString),
    field('clearedAt', graphQLString),
    field('clearReason', graphQLString),
    field('historyLifecycleEligible', graphQLBoolean),
    field('surface', graphQLString.nonNullable()),
    field('itemKind', graphQLString.nonNullable()),
    field('forwardOutcome', graphQLString),
    field('forwardCount', graphQLInt),
    field('digestCount', graphQLInt),
    field('eventTotal', graphQLInt),
    field('eventUnseenCount', graphQLInt),
    field(
      'eventsPreview',
      GraphQLListType(type.nonNullable()).nonNullable(),
    ),
    // U10d (§0.1a) — grouped `beacon:` rows only. `provenanceJson` is the
    // verbatim `inbox_provenance_data` document, so the client parses it with
    // the `InboxProvenance` it already has rather than a second DTO.
    field('provenanceJson', graphQLString),
    field('beaconAuthorId', graphQLString),
    field('beaconAuthorName', graphQLString),
    field('beaconAuthorImageId', graphQLString),
    field('beaconImageId', graphQLString),
    field('beaconEndAt', graphQLString),
    field('allowsForward', graphQLBoolean),
    // The Request a row is about, behind the content wall (null otherwise).
    field('beaconTitle', graphQLString),
    // Post projection: `beacon.kind` (0 Request, 1 Post), the root message
    // excerpt and the first root image id; the last two are null on Requests.
    field('beaconKind', graphQLInt),
    field('postRootExcerpt', graphQLString),
    field('postRootImageId', graphQLString),
    field('relatedBeaconTitle', graphQLString),
  ]);
  return type;
}();
final gqlTypeAttentionSurfaceSummary =
    GraphQLObjectType('AttentionSurfaceSummary', null)
      ..fields.addAll([
        // Account-wide History totals are separate from the §6 indicators.
        field('unreadTotal', graphQLInt),
        field('needsYouTotal', graphQLInt),
        field('myDeskDot', graphQLBoolean.nonNullable()),
        field('myDeskCount', graphQLInt.nonNullable()),
        field('forYouDot', graphQLBoolean.nonNullable()),
        // U16c-1 — enablement for the For You *Dismiss all* control. Not
        // `forYouDot`: that includes the pinned decision zone the sweep never
        // touches.
        field('forYouSweepEligible', graphQLBoolean.nonNullable()),
        // The same, for a sweep that leaves outcome rows alone (Read all).
        field('forYouReceiptSweepEligible', graphQLBoolean.nonNullable()),
      ]);

/// U088 — what `BeaconLobby` returns: the lobby's thread scope id and what
/// the caller may do there (the author also gets the banned list).
final gqlTypeBeaconLobby = GraphQLObjectType('BeaconLobby', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('lobbyId', graphQLString.nonNullable()),
    field('isAuthor', graphQLBoolean.nonNullable()),
    // Inside already (live offer, admitted, steward), not the author: the
    // header is not "ask before offering" for them (#657).
    field('isHelper', graphQLBoolean.nonNullable()),
    // False from Final check on: nobody can offer help any more (#657).
    field('takesOffers', graphQLBoolean.nonNullable()),
    // The Request author, so the author's answers are marked (#657).
    field('authorId', graphQLString.nonNullable()),
    field('canPost', graphQLBoolean.nonNullable()),
    // Why the caller reads only (`QuestionsLimitReason.wire`), or null.
    field('readOnlyReason', graphQLString),
    // Never `.nonNullable()` on a list type (project GraphQL rule).
    field('bannedUserIds', GraphQLListType(graphQLString.nonNullable())),
    // Author only: the removed people with their names, so the screen never
    // depends on route arguments for them.
    field(
      'banned',
      GraphQLListType(gqlTypeBeaconLobbyBannedUser.nonNullable()),
    ),
  ]);

final gqlTypeBeaconLobbyBannedUser =
    GraphQLObjectType('BeaconLobbyBannedUser', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('title', graphQLString.nonNullable()),
      ]);

/// Request Questions — whether to show the entry row (never creates the
/// scope, never throws for "no access").
final gqlTypeBeaconLobbyAccess = GraphQLObjectType('BeaconLobbyAccess', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('canRead', graphQLBoolean.nonNullable()),
    field('canPost', graphQLBoolean.nonNullable()),
    field('messageCount', graphQLInt.nonNullable()),
    field('unreadCount', graphQLInt.nonNullable()),
    // Why the caller reads only or cannot open Questions
    // (`QuestionsLimitReason.wire`: closed, cant_help, withdrew, declined,
    // removed), or null. Only ever about the caller.
    field('readOnlyReason', graphQLString),
    // The caller is inside already (live offer, admitted, steward), not the
    // author; and whether the Request still takes offers (#657).
    field('isHelper', graphQLBoolean.nonNullable()),
    field('takesOffers', graphQLBoolean.nonNullable()),
  ]);

final gqlTypeAttentionReconcileResult =
    GraphQLObjectType('AttentionReconcileResult', null)
      ..fields.addAll([
        field('createdObligationCount', graphQLInt.nonNullable()),
        field('settledObligationCount', graphQLInt.nonNullable()),
        field('unrepairableObligationCount', graphQLInt.nonNullable()),
        field('summary', gqlTypeAttentionSurfaceSummary.nonNullable()),
      ]);

final gqlTypeAttentionClearSnapshot =
    GraphQLObjectType('AttentionClearSnapshot', null)
      ..fields.addAll([
        field('snapshotToken', graphQLString.nonNullable()),
        field(
          'receiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('outcomeGeneration', graphQLInt.nonNullable()),
        field('decisionRevision', graphQLInt.nonNullable()),
      ]);

final gqlTypeAttentionClearResult =
    GraphQLObjectType('AttentionClearResult', null)
      ..fields.addAll([
        field('operationId', graphQLString.nonNullable()),
        field(
          'appliedReceiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'skippedReceiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'deniedReceiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('status', graphQLString.nonNullable()),
        // U15R-a / R3: an explicit dismissal is undoable for a bounded window
        // (contract §4, D13), so it carries the same offer a sweep does. Null
        // when the operation cleared nothing — there is no affordance then.
        field('undoToken', graphQLString),
        field('undoDeadline', graphQLString),
      ]);

/// One member a sweep refused, and why. A skip without a reason is not a
/// report: "the forward is awaiting your answer again" and "you may no longer
/// read this" are different facts about the world.
final gqlTypeAttentionSweepMember =
    GraphQLObjectType('AttentionSweepMember', null)
      ..fields.addAll([
        field('kind', graphQLString.nonNullable()),
        field('id', graphQLString.nonNullable()),
        field('reason', graphQLString),
      ]);

/// Result of `attentionDismissAll`. `appliedCount` counts both axes, because
/// one sweep spans both: receipts on `cleared_at`, outcomes on
/// `tombstone_dismissed_at`.
final gqlTypeAttentionDismissAllResult =
    GraphQLObjectType('AttentionDismissAllResult', null)
      ..fields.addAll([
        field('operationId', graphQLString.nonNullable()),
        field(
          'appliedReceiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'appliedOutcomeBeaconIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('appliedCount', graphQLInt.nonNullable()),
        field(
          'skipped',
          GraphQLListType(
            gqlTypeAttentionSweepMember.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'failed',
          GraphQLListType(
            gqlTypeAttentionSweepMember.nonNullable(),
          ).nonNullable(),
        ),
        field('pendingCount', graphQLInt.nonNullable()),
        field('status', graphQLString.nonNullable()),
        // The undo window this sweep opened, if it cleared anything. Both are
        // null together: no token means no undo affordance to offer.
        field('undoToken', graphQLString),
        field('undoDeadline', graphQLString),
      ]);

/// One member an undo did not restore, and why. Same shape as the sweep's
/// member, different vocabulary: a sweep refuses to clear, an undo refuses to
/// put back, and the reasons are not interchangeable.
final gqlTypeAttentionUndoMember =
    GraphQLObjectType('AttentionUndoMember', null)
      ..fields.addAll([
        field('kind', graphQLString.nonNullable()),
        field('id', graphQLString.nonNullable()),
        field('reason', graphQLString),
      ]);

/// Result of `attentionUndo`.
///
/// `refusal` is set only when the whole operation was refused — an expired
/// window, an operation that is not the caller's, one that never applied
/// anything. It is a value rather than an error precisely because "the undo
/// window has passed" is a thing a person is told, not a thing that fails.
final gqlTypeAttentionUndoResult =
    GraphQLObjectType('AttentionUndoResult', null)
      ..fields.addAll([
        field('operationId', graphQLString.nonNullable()),
        field(
          'restoredReceiptIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'restoredOutcomeBeaconIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('restoredCount', graphQLInt.nonNullable()),
        field(
          'skipped',
          GraphQLListType(
            gqlTypeAttentionUndoMember.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'failed',
          GraphQLListType(
            gqlTypeAttentionUndoMember.nonNullable(),
          ).nonNullable(),
        ),
        field('status', graphQLString.nonNullable()),
        field('refusal', graphQLString),
      ]);

final gqlTypeAttentionSummary = GraphQLObjectType('AttentionSummary', null)
  ..fields.addAll([
    field('unreadTotal', graphQLInt.nonNullable()),
    field('needsYouTotal', graphQLInt.nonNullable()),
  ]);

final gqlTypeAttentionPage = GraphQLObjectType('AttentionPage', null)
  ..fields.addAll([
    field(
      'items',
      GraphQLListType(gqlTypeAttentionReceipt.nonNullable()).nonNullable(),
    ),
    field('nextCursor', graphQLString),
  ]);

final gqlTypeAttentionFeed = GraphQLObjectType('AttentionFeed', null)
  ..fields.addAll([
    field('summary', gqlTypeAttentionSummary.nonNullable()),
    field('page', gqlTypeAttentionPage.nonNullable()),
  ]);

final gqlTypeAttentionMarkers = GraphQLObjectType('AttentionMarkers', null)
  ..fields.addAll([
    field(
      'unreadBeaconIds',
      GraphQLListType(graphQLString.nonNullable()).nonNullable(),
    ),
  ]);

final gqlTypeMyWorkBeaconAttention =
    GraphQLObjectType('MyWorkBeaconAttention', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('unseenCount', graphQLInt.nonNullable()),
        field('latestUnseen', gqlTypeAttentionReceipt),
        field(
          'liveObligations',
          GraphQLListType(gqlTypeAttentionReceipt.nonNullable()).nonNullable(),
        ),
        // U10c - the `Needs you` sort keys, exposed so the desk orders by the
        // contract's key instead of `Beacon.updatedAt`.
        field('needsYouAt', graphQLString),
        field('firstEntryAt', graphQLString),
      ]);

final gqlTypeActivityOfferSortRow =
    GraphQLObjectType('ActivityOfferSortRow', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        // U10c - the position key the zone is ordered by; the field below is
        // the latest-event key, which is rendered and never ordered by.
        field('listPositionAt', graphQLString.nonNullable()),
        field('effectiveActivityAt', graphQLString.nonNullable()),
        field('latestForwardAt', graphQLString.nonNullable()),
        field('unseen', graphQLBoolean.nonNullable()),
        field('eventTotal', graphQLInt.nonNullable()),
        field('eventUnseenCount', graphQLInt.nonNullable()),
        field(
          'eventsPreview',
          GraphQLListType(gqlTypeAttentionReceipt.nonNullable()).nonNullable(),
        ),
        // Plan C6 - the viewer's pending author invite on this Request.
        field('inviteId', graphQLString),
        // #725 - the viewer's latest author invite here was declined.
        field('declinedInvite', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeActivityOfferPage = GraphQLObjectType('ActivityOfferPage', null)
  ..fields.addAll([
    field(
      'items',
      GraphQLListType(gqlTypeActivityOfferSortRow.nonNullable()).nonNullable(),
    ),
    field('totalCount', graphQLInt.nonNullable()),
    field('nextCursor', graphQLString),
  ]);

final gqlTypeActivityQuietForward =
    GraphQLObjectType('ActivityQuietForward', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('kind', graphQLInt.nonNullable()),
        field('listPositionAt', graphQLString.nonNullable()),
        field(
          'senders',
          GraphQLListType(
            gqlTypeForwardRemovalPerson.nonNullable(),
          ).nonNullable(),
        ),
        field('totalDistinctSenders', graphQLInt.nonNullable()),
      ]);

final gqlTypeActivityQuietForwardPage =
    GraphQLObjectType('ActivityQuietForwardPage', null)
      ..fields.addAll([
        field(
          'items',
          GraphQLListType(
            gqlTypeActivityQuietForward.nonNullable(),
          ).nonNullable(),
        ),
        field('totalCount', graphQLInt.nonNullable()),
        field('nextCursor', graphQLString),
      ]);

final gqlTypeActivityBeaconAttention =
    GraphQLObjectType('ActivityBeaconAttention', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('eventTotal', graphQLInt.nonNullable()),
        field('unseenCount', graphQLInt.nonNullable()),
        field('latestAt', graphQLString.nonNullable()),
        field(
          'events',
          GraphQLListType(gqlTypeAttentionReceipt.nonNullable()).nonNullable(),
        ),
        field('nextCursor', graphQLString),
      ]);

/// Payload returned by `RoomMessageCreate`.
final gqlTypeRoomMessageCreatePayload =
    GraphQLObjectType('RoomMessageCreatePayload', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
      ]);

final _gqlTypePhantomHandoverLink =
    GraphQLObjectType('PhantomHandoverLink', null)
      ..fields.addAll([
        field('phantomId', graphQLString.nonNullable()),
        field('inviteUrl', graphQLString.nonNullable()),
      ]);

/// Result of `postPublish`.
final gqlTypePostPublishResult = GraphQLObjectType('PostPublishResult', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('rootMessageId', graphQLString.nonNullable()),
    field('expiresAt', graphQLString),
    field(
      'phantomHandoverLinks',
      GraphQLListType(_gqlTypePhantomHandoverLink.nonNullable()).nonNullable(),
    ),
  ]);

/// Quoted fact revision snapshot on a room message (issue #181 plan §8.11).
final gqlTypeRoomMessageQuotedFact =
    GraphQLObjectType('RoomMessageQuotedFact', null)
      ..fields.addAll([
        field('factCardId', graphQLString.nonNullable()),
        field('seq', graphQLInt.nonNullable()),
        field('text', graphQLString.nonNullable()),
        field('pinnedById', graphQLString),
        field('pinnedByTitle', graphQLString.nonNullable()),
        field('visibility', graphQLInt.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('currentSeq', graphQLInt.nonNullable()),
        field('attachmentsJson', graphQLString.nonNullable()),
      ]);

/// V2 room chat message row (minimal projection).
final gqlTypeRoomMessageRow = GraphQLObjectType('RoomMessageRow', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('beaconId', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('body', graphQLString.nonNullable()),
    field('createdAt', graphQLString.nonNullable()),
    field('editedAt', graphQLString),
    field('viaAgent', graphQLBoolean.nonNullable()),
    field('semanticMarker', graphQLInt),
    field('systemMessageKind', graphQLInt),
    field('linkedBlockerId', graphQLString),
    field('linkedFactCardId', graphQLString),
    field('linkedPollingId', graphQLString),
    field('promotedChildBeaconId', graphQLString),
    field('linkedItemId', graphQLString),
    field('linkedEventKind', graphQLInt),
    field('linkedItemKind', graphQLInt),
    field('linkedItemStatus', graphQLInt),
    field('linkedItemTitle', graphQLString),
    field('linkedItemBody', graphQLString),
    field('linkedItemCreatorId', graphQLString),
    field('linkedItemTargetPersonId', graphQLString),
    field('linkedItemCreatedAt', graphQLString),
    field('linkedItemUpdatedAt', graphQLString),
    field('linkedItemLinkedMessageId', graphQLString),
    field('linkedItemResolvedAt', graphQLString),
    field('pollDataJson', graphQLString),
    // Per-viewer «Who'll take it?» payload; null when the viewer sees none.
    field('batonDataJson', graphQLString),
    field('systemPayloadJson', graphQLString),
    field('authorTitle', graphQLString.nonNullable()),
    field('authorHasPicture', graphQLBoolean.nonNullable()),
    field('authorPicHeight', graphQLInt.nonNullable()),
    field('authorPicWidth', graphQLInt.nonNullable()),
    field('authorBlurHash', graphQLString.nonNullable()),
    field('authorImageId', graphQLString.nonNullable()),
    field('reactionsJson', graphQLString),
    field('myReaction', graphQLString),
    field('reactorsJson', graphQLString),
    field('attachmentsJson', graphQLString.nonNullable()),
    field('mentionSpansJson', graphQLString.nonNullable()),
    field(
      'mentions',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    // DORMANT(item-threads): always null in production; General is thread_item_id IS NULL.
    // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
    field('threadItemId', graphQLString),
    field('replyToMessageId', graphQLString),
    field('replyToAuthorId', graphQLString),
    field('replyToAuthorTitle', graphQLString),
    field('replyToBodyExcerpt', graphQLString),
    field('replyToHasAttachments', graphQLBoolean),
    field('quotedFact', gqlTypeRoomMessageQuotedFact),
  ]);

/// `beacon_room_state` row — one per beacon.
final gqlTypeBeaconRoomStateRow = GraphQLObjectType('BeaconRoomStateRow', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('currentLine', graphQLString.nonNullable()),
    field('openBlockerId', graphQLString),
    field('openBlockerTitle', graphQLString),
    field('lastRoomMeaningfulChange', graphQLString),
    field('updatedAt', graphQLString.nonNullable()),
    field('updatedBy', graphQLString),
    // Base revision a next-step save sends back (#517).
    field('currentLineRevision', graphQLInt.nonNullable()),
  ]);

final gqlTypeParticipantBroughtBy =
    GraphQLObjectType('ParticipantBroughtBy', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
      ]);

/// Participant row for BeaconParticipantList (selection via V2 only).
final gqlTypeBeaconParticipantRow =
    GraphQLObjectType('BeaconParticipantRow', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('userId', graphQLString.nonNullable()),
        field('userTitle', graphQLString.nonNullable()),
        field('userHasPicture', graphQLBoolean.nonNullable()),
        field('userPicHeight', graphQLInt.nonNullable()),
        field('userPicWidth', graphQLInt.nonNullable()),
        field('userBlurHash', graphQLString.nonNullable()),
        field('userImageId', graphQLString.nonNullable()),
        field('userHandle', graphQLString),
        field('broughtById', graphQLString),
        field('broughtBy', gqlTypeParticipantBroughtBy),
        field('broughtHow', graphQLString),
        field('role', graphQLInt.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('roomAccess', graphQLInt.nonNullable()),
        field('offerNote', graphQLString),
        field('nextMoveText', graphQLString),
        field('nextMoveStatus', graphQLInt),
        field('nextMoveSource', graphQLInt),
        field('linkedMessageId', graphQLString),
        field('opened', graphQLBoolean.nonNullable()),
        field('lastSeenRoomAt', graphQLString),
        field('roleLabel', graphQLString),
        field('createdAt', graphQLString.nonNullable()),
        field('updatedAt', graphQLString.nonNullable()),
      ]);

/// Peer read watermark for BeaconRoomReadWatermarks (V2 only).
final gqlTypeRoomReadWatermark = GraphQLObjectType('v2_RoomReadWatermark', null)
  ..fields.addAll([
    field('userId', graphQLString.nonNullable()),
    field('lastSeenAt', graphQLString.nonNullable()),
    field('userTitle', graphQLString.nonNullable()),
    field('userHasPicture', graphQLBoolean.nonNullable()),
    field('userImageId', graphQLString.nonNullable()),
    field('userBlurHash', graphQLString.nonNullable()),
    field('userPicHeight', graphQLInt.nonNullable()),
    field('userPicWidth', graphQLInt.nonNullable()),
  ]);

/// #766: a member who has seen a Request's latest next-step update.
final gqlTypeBeaconUpdateReader = GraphQLObjectType('BeaconUpdateReader', null)
  ..fields.addAll([
    field('userId', graphQLString.nonNullable()),
    field('seenAt', graphQLString.nonNullable()),
    field('userTitle', graphQLString.nonNullable()),
    field('userHasPicture', graphQLBoolean.nonNullable()),
    field('userImageId', graphQLString.nonNullable()),
    field('userBlurHash', graphQLString.nonNullable()),
    field('userPicHeight', graphQLInt.nonNullable()),
    field('userPicWidth', graphQLInt.nonNullable()),
  ]);

/// `beacon_fact_card` projection for BeaconFactCardList (V2 only).
final gqlTypeBeaconFactCardRow = GraphQLObjectType('BeaconFactCardRow', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('beaconId', graphQLString.nonNullable()),
    field('factText', graphQLString.nonNullable()),
    field('visibility', graphQLInt.nonNullable()),
    field('pinnedBy', graphQLString.nonNullable()),
    field('pinnedByTitle', graphQLString.nonNullable()),
    field('sourceMessageId', graphQLString),
    field('status', graphQLInt.nonNullable()),
    field('createdAt', graphQLString.nonNullable()),
    field('updatedAt', graphQLString),
    field('attachmentsJson', graphQLString.nonNullable()),
    field('revisionSeq', graphQLInt.nonNullable()),
    field('lastEditedBy', graphQLString),
    field('lastEditedByTitle', graphQLString),
    field('lastEditedAt', graphQLString),
    field('otherEditorCount', graphQLInt.nonNullable()),
    field('historyTruncated', graphQLBoolean.nonNullable()),
    field('originBeaconKind', graphQLInt),
    field('savedByMe', graphQLBoolean.nonNullable()),
  ]);

final gqlTypeBeaconFactCardOriginResult =
    GraphQLObjectType('BeaconFactCardOriginResult', null)
      ..fields.addAll([
        field('available', graphQLBoolean.nonNullable()),
        field('beaconId', graphQLString),
        field('factCardId', graphQLString),
        field('beaconKind', graphQLInt),
        field('changedSinceCopy', graphQLBoolean),
        field('canSeeCopiedRevision', graphQLBoolean),
        field('copiedRevisionSeq', graphQLInt),
      ]);

final gqlTypeBeaconFactCardSavedRow =
    GraphQLObjectType('BeaconFactCardSavedRow', null)
      ..fields.addAll([
        field('factCardId', graphQLString.nonNullable()),
        field('available', graphQLBoolean.nonNullable()),
        field('beaconId', graphQLString),
        field('beaconKind', graphQLInt),
        field('factText', graphQLString),
        field('attachmentsJson', graphQLString),
      ]);

final gqlTypeBeaconFactCardSearchRow =
    GraphQLObjectType('BeaconFactCardSearchRow', null)
      ..fields.addAll([
        field('factCardId', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('beaconKind', graphQLInt.nonNullable()),
        field('factText', graphQLString.nonNullable()),
        field('attachmentsJson', graphQLString.nonNullable()),
        field('saved', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeBeaconFactCopyDestinationRow =
    GraphQLObjectType('BeaconFactCopyDestinationRow', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('kind', graphQLInt.nonNullable()),
        field('title', graphQLString.nonNullable()),
        field('isDraft', graphQLBoolean.nonNullable()),
        field('expiresAt', graphQLString),
      ]);

final gqlTypeBeaconFactHistoryEntryRow =
    GraphQLObjectType('v2_BeaconFactHistoryEntryRow', null)
      ..fields.addAll([
        field('entry', graphQLString.nonNullable()),
        field('entryKey', graphQLString.nonNullable()),
        field('seq', graphQLInt),
        field('kind', graphQLInt.nonNullable()),
        field('factText', graphQLString),
        field('restoredFromSeq', graphQLInt),
        field('visibilityFrom', graphQLInt),
        field('visibilityTo', graphQLInt),
        field('actorId', graphQLString),
        field('actorTitle', graphQLString.nonNullable()),
        field('createdAt', graphQLString.nonNullable()),
      ]);

final gqlTypeBeaconFactCardRevisionsPage =
    GraphQLObjectType('v2_BeaconFactCardRevisionsPage', null)
      ..fields.addAll([
        field(
          'entries',
          GraphQLListType(
            gqlTypeBeaconFactHistoryEntryRow.nonNullable(),
          ).nonNullable(),
        ),
        field('nextCursor', graphQLString),
      ]);

/// [FactCopyOutcome] names, the outcome of BeaconFactCardCopy.
final gqlEnumBeaconFactCardCopyOutcome = enumTypeFromStrings(
  'BeaconFactCardCopyOutcome',
  [for (final o in FactCopyOutcome.values) o.name],
);

final gqlTypeBeaconFactCardCopyResult =
    GraphQLObjectType('BeaconFactCardCopyResult', null)
      ..fields.addAll([
        field('factCardId', graphQLString.nonNullable()),
        field('outcome', gqlEnumBeaconFactCardCopyOutcome.nonNullable()),
      ]);

/// `beacon_activity_event` projection for BeaconActivityEventList (V2).
final gqlTypeBeaconActivityEventRow =
    GraphQLObjectType('BeaconActivityEventRow', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('visibility', graphQLInt.nonNullable()),
        field('type', graphQLInt.nonNullable()),
        field('actorId', graphQLString),
        field('targetUserId', graphQLString),
        field('sourceMessageId', graphQLString),
        field('coordinationItemId', graphQLString),
        field('diffJson', graphQLString),
        field('createdAt', graphQLString.nonNullable()),
      ]);

/// Inbox / My Work: per-beacon room visibility + unread (V2 batch).
final gqlTypeInboxRoomContextRow =
    GraphQLObjectType('InboxRoomContextRow', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('isRoomMember', graphQLBoolean.nonNullable()),
        field('currentLine', graphQLString),
        field('lastRoomMeaningfulChange', graphQLString),
        field('nextMoveText', graphQLString),
        field('roomUnreadCount', graphQLInt.nonNullable()),
        // The Questions part of roomUnreadCount, so a client-side discussion
        // read watermark cannot hide an unread Question.
        field('questionsUnreadCount', graphQLInt.nonNullable()),
        // Room holding the oldest unread message: discussion | questions.
        field('unreadRoom', graphQLString),
        field('lastSeenAt', graphQLString),
        field('openBlockerTitle', graphQLString),
        field('openBlockerCreatorId', graphQLString),
        field('openBlockerTargetPersonId', graphQLString),
        field('openBlockerResponsibleUserId', graphQLString),
        field('openBlockerCreatedAt', graphQLString),
        field('openBlockerCreatorDisplayName', graphQLString),
        field('openBlockerCreatorImageId', graphQLString),
        field('openBlockerCreatorHasPicture', graphQLBoolean),
        field('publicFactSnippet', graphQLString),
        // Request plan («либретто», #220) slice of the viewer (plan §4.9):
        // {done,total,overdueMine,current,alsoActive,next,pendingAck,now}.
        field('planSliceJson', graphQLString),
        // U087 — latest change in the discussion (message, next step or a
        // logged event such as a status change) and the latest member
        // message, for the Requests list's order and "latest" line.
        field('lastActivityAt', graphQLString),
        field('lastMessageAt', graphQLString),
        field('lastMessageText', graphQLString),
        field('postRootExcerpt', graphQLString),
        field('lastMessageAuthorId', graphQLString),
        field('lastMessageAuthorName', graphQLString),
        // #498 — what a message with no text carries: image, file, poll or
        // fact (null for a text message), so the card can say "📷 Photo".
        field('lastMessageKind', graphQLString),
        // #487 — the Request's immediate parent, only when the viewer may
        // read it (null for a top-level Request or a hidden parent), so the
        // Requests list can say "Part of: …" on a child card.
        field('parentBeaconId', graphQLString),
        field('parentTitle', graphQLString),
      ]);

/// Result of marking a beacon room (or thread) as seen.
final gqlTypeBeaconRoomSeenResult =
    GraphQLObjectType('BeaconRoomSeenResult', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        // DORMANT(item-threads): item-thread id in seen result; always null in production.
        // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
        field('threadItemId', graphQLString),
        field('seenAt', graphQLString.nonNullable()),
      ]);

/// B077b — the viewer's account-wide «offer accepted» sub-card dismissals.
final gqlTypeOfferAcceptedDismissals =
    GraphQLObjectType('OfferAcceptedDismissals', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field(
          'beaconIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
      ]);

/// #766: result of a member opening the Request view.
final gqlTypeBeaconUpdateSeenResult =
    GraphQLObjectType('BeaconUpdateSeenResult', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('seenAt', graphQLString.nonNullable()),
      ]);

/// Result of marking the beacon People tab as seen (author/steward watermark).
final gqlTypeBeaconPeopleSeenResult =
    GraphQLObjectType('BeaconPeopleSeenResult', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('seenAt', graphQLString.nonNullable()),
      ]);

final gqlTypeAuthResponse = GraphQLObjectType('AuthResponse', null)
  ..fields.addAll([
    field('requestLapsed', graphQLBoolean),
    field('subject', graphQLString.nonNullable()),
    field('expires_in', graphQLInt.nonNullable()),
    field('token_type', graphQLString.nonNullable()),
    field('access_token', graphQLString.nonNullable()),
    field('refresh_token', graphQLString),
  ]);

final gqlTypeBeacon = GraphQLObjectType('Beacon', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('addressLabel', graphQLString),
    field('coverImageId', graphQLString),
    field('coverSource', graphQLInt.nonNullable()),
    field('coverThumbImageId', graphQLString),
    field('heroIconId', graphQLString),
    field('heroColorId', graphQLString),
    field('isDiscoverable', graphQLBoolean.nonNullable()),
  ]);

/// `beaconAddImage` result: legacy compatibility `id` (beacon id) plus the
/// exact uploaded `imageId` and the refreshed beacon (§2.3).
final gqlTypeBeaconImageAdded = GraphQLObjectType('BeaconImageAdded', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('imageId', graphQLString.nonNullable()),
    field('beacon', gqlTypeBeacon.nonNullable()),
  ]);

/// `beaconStageImage` result: the staged image is invisible until
/// `beaconSetMedia` promotes it (§2.3, §3.3).
final gqlTypeBeaconImageStaged = GraphQLObjectType('BeaconImageStaged', null)
  ..fields.addAll([
    field('imageId', graphQLString.nonNullable()),
    field('beaconId', graphQLString.nonNullable()),
  ]);

/// Per-recipient forward record from the current user's perspective.
final gqlTypeMyForwardRecipient = GraphQLObjectType('MyForwardRecipient', null)
  ..fields.addAll([
    field('edgeId', graphQLString.nonNullable()),
    field('recipientId', graphQLString.nonNullable()),
    field('note', graphQLString.nonNullable()),
    field('readAt', graphQLString),
    field('hasOnwardChild', graphQLBoolean.nonNullable()),
    field('recipientRejected', graphQLBoolean.nonNullable()),
  ]);

/// V2-only: forward-screen involvement id sets (see `beaconInvolvement` query).
/// List fields are nullable in GraphQL to match Hasura remote-schema merge; resolver always returns lists.
final gqlTypeBeaconInvolvement = GraphQLObjectType('BeaconInvolvement', null)
  ..fields.addAll([
    field('beaconId', graphQLString),
    field(
      'forwardedToIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'helpOfferedIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'withdrawnIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'declinedOfferIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'rejectedIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'watchingIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'onwardForwarderIds',
      GraphQLListType(graphQLString.nonNullable()),
    ),
    field(
      'myForwardedRecipients',
      GraphQLListType(gqlTypeMyForwardRecipient.nonNullable()),
    ),
  ]);

/// Result of `beaconForward`.
final gqlTypeForwardDeliveryResult =
    GraphQLObjectType('ForwardDeliveryResult', null)
      ..fields.addAll([
        field('batchId', graphQLString.nonNullable()),
        field(
          'deliveredRecipientIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'availabilitySkippedRecipientIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'alreadyForwardedRecipientIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'blockedSkippedRecipientIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
      ]);

final gqlTypeForwardRemovalPerson =
    GraphQLObjectType('ForwardRemovalPerson', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
      ]);

/// Result of the `forwardRemove` family. `applied` is false when something
/// newer has overtaken the decision; then nothing changed.
final gqlTypeForwardRemoval = GraphQLObjectType('ForwardRemoval', null)
  ..fields.addAll([
    field('applied', graphQLBoolean.nonNullable()),
    field('decisionId', graphQLString),
    field(
      'forwarders',
      GraphQLListType(gqlTypeForwardRemovalPerson.nonNullable()).nonNullable(),
    ),
  ]);

/// In this schema a field called "quiet" is about the setting
/// (`noisyWallEnabled`), so the people it leads to are `silenced` here.
///
/// A pending question whether to quiet `senderId` for one `beacon.kind`.
final gqlTypeQuietOffer = GraphQLObjectType('QuietOffer', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('senderId', graphQLString.nonNullable()),
    field('kind', graphQLInt.nonNullable()),
  ]);

/// `source` is `automatic`, `accepted` or `manual`. A manual quiet covers every
/// kind (null) and has no end.
final gqlTypeActiveQuiet = GraphQLObjectType('ActiveQuiet', null)
  ..fields.addAll([
    field('senderId', graphQLString.nonNullable()),
    field('kind', graphQLInt),
    field('source', graphQLString.nonNullable()),
    field('endsAt', graphQLDate),
  ]);

final gqlTypeQuietForwards = GraphQLObjectType('QuietForwards', null)
  ..fields.addAll([
    field(
      'offers',
      GraphQLListType(gqlTypeQuietOffer.nonNullable()).nonNullable(),
    ),
    field(
      'silenced',
      GraphQLListType(gqlTypeActiveQuiet.nonNullable()).nonNullable(),
    ),
  ]);

/// `applied` is false, and `silenced` null, when the offer is no longer open.
final gqlTypeQuietOfferAcceptance =
    GraphQLObjectType('QuietOfferAcceptance', null)
      ..fields.addAll([
        field('applied', graphQLBoolean.nonNullable()),
        field('silenced', gqlTypeActiveQuiet),
      ]);

/// `applied` is false when the offer is no longer open or there was nothing to
/// undo; then nothing changed.
final gqlTypeQuietForwardsChange = GraphQLObjectType(
  'QuietForwardsChange',
  null,
)..fields.add(field('applied', graphQLBoolean.nonNullable()));

/// `changeId` is what an Undo takes back; null when the sender was already
/// quiet by hand.
final gqlTypeQuietSenderChange = GraphQLObjectType('QuietSenderChange', null)
  ..fields.add(field('changeId', graphQLString));

/// One forward edge for the forwards-graph view (V2 `beaconForwardGraph`).
final gqlTypeForwardGraphEdge = GraphQLObjectType('ForwardGraphEdge', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('beaconId', graphQLString.nonNullable()),
    field('senderId', graphQLString.nonNullable()),
    field('recipientId', graphQLString.nonNullable()),
    field('parentEdgeId', graphQLString),
    field('batchId', graphQLString),
    // beaconForwardGraph only (null on beaconHelpOffererForwardPath): replay time, both ends and recipient states.
    // readAt and declinedInvite are null unless the viewer is the author or
    // this edge's sender.
    field('createdAt', graphQLString),
    field('sender', gqlTypeHelpPathNode),
    field('recipient', gqlTypeHelpPathNode),
    field('forwardedOn', graphQLBoolean),
    field('offerStatus', gqlEnumForwardRecipientOfferStatus),
    field('readAt', graphQLString),
    field('declinedInvite', graphQLBoolean),
    field('preapprovedAt', graphQLString),
    field('preapprovalConsumedAt', graphQLString),
    field('preapprovalRevokedAt', graphQLString),
    field('recipientPreapproved', graphQLBoolean),
  ]);

final gqlEnumForwardRecipientOfferStatus = enumTypeFromStrings(
  'ForwardRecipientOfferStatus',
  [for (final status in ForwardRecipientOfferStatus.values) status.name],
);

/// A named participant or a consecutive run of people hidden by a block.
final gqlTypeHelpPathNode = GraphQLObjectType('HelpPathNode', null)
  ..fields.addAll([
    field('userId', graphQLString),
    field('displayName', graphQLString),
    field('anonymousCount', graphQLInt.nonNullable()),
  ]);

/// Forward graph edges plus the canonical path for eligible path viewers.
final gqlTypeForwardGraphResult = GraphQLObjectType('ForwardGraphResult', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('viewerId', graphQLString),
    field(
      'helpOffererIds',
      GraphQLListType(graphQLString.nonNullable()).nonNullable(),
    ),
    field(
      'edges',
      GraphQLListType(gqlTypeForwardGraphEdge.nonNullable()).nonNullable(),
    ),
    field(
      'path',
      GraphQLListType(gqlTypeHelpPathNode.nonNullable()).nonNullable(),
    ),
  ]);

/// Bounded network provenance for one Forward candidate.
final gqlTypeForwardCandidateConnectionNode =
    GraphQLObjectType(
        'ForwardCandidateConnectionNode',
        null,
      )
      ..fields.addAll([
        field('kind', graphQLString.nonNullable()),
        field('id', graphQLString),
        field('displayName', graphQLString),
        field('image', gqlTypeImagePublic),
      ]);

final gqlTypeForwardCandidateContext =
    GraphQLObjectType(
        'ForwardCandidateContext',
        null,
      )
      ..fields.addAll([
        field('candidate_joined_at', graphQLDate),
        field('status', graphQLString.nonNullable()),
        field(
          'nodes',
          GraphQLListType(
            gqlTypeForwardCandidateConnectionNode.nonNullable(),
          ).nonNullable(),
        ),
      ]);

/// Constellation field peer profile (display only — no scores).
final gqlTypeConstellationPeer =
    GraphQLObjectType(
        'ConstellationPeer',
        null,
      )
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('mergedPhantomId', graphQLString),
        field('removalRequested', graphQLBoolean),
        field('hasPrivateAvatar', graphQLBoolean),
        field('privateAvatarObjectKey', graphQLString),
        field('displayName', graphQLString),
        field('handle', graphQLString),
        field('image', gqlTypeImagePublic),
        field('pinState', graphQLString),
        field('visible', graphQLBoolean.nonNullable()),
        // A contact node without content (#246): a direct contact outside
        // the viewer's visible set; identity only, no handle, and no edge
        // but the viewer's own.
        field('contactOnly', graphQLBoolean.nonNullable()),
        // Deleted-person tombstones carry identity only, with no New flag.
        field('isNew', graphQLBoolean),
        field('autoTagKinds', GraphQLListType(graphQLInt.nonNullable())),
        field('presence', graphQLString.nonNullable()),
        field('temporaryBeaconId', graphQLString),
        field(
          'bondContexts',
          GraphQLListType(
            gqlTypeConstellationBondContext.nonNullable(),
          ).nonNullable(),
        ),
      ]);

/// A Request shared with a bond peer.
final gqlTypeConstellationBondContext =
    GraphQLObjectType(
        'ConstellationBondContext',
        null,
      )
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('title', graphQLString.nonNullable()),
      ]);

/// Two-tier trust edge between constellation peers (ids + tier only).
final gqlTypeConstellationEdge =
    GraphQLObjectType(
        'ConstellationEdge',
        null,
      )
      ..fields.addAll([
        field('src', graphQLString.nonNullable()),
        field('dst', graphQLString.nonNullable()),
        field('tier', graphQLInt.nonNullable()),
      ]);

final gqlTypeConstellationFieldEvent =
    GraphQLObjectType('ConstellationFieldEvent', null)
      ..fields.addAll([
        field('key', graphQLString.nonNullable()),
        field('type', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('title', graphQLString.nonNullable()),
        field('occurredAt', graphQLString.nonNullable()),
        field('authorId', graphQLString.nonNullable()),
        field('authorName', graphQLString.nonNullable()),
        field('authorImage', gqlTypeImagePublic),
      ]);

final gqlTypeConstellationFieldEvents =
    GraphQLObjectType('ConstellationFieldEvents', null)
      ..fields.addAll([
        field('capped', graphQLBoolean.nonNullable()),
        field(
          'events',
          GraphQLListType(
            gqlTypeConstellationFieldEvent.nonNullable(),
          ).nonNullable(),
        ),
      ]);

final gqlTypeDashboardEventSnapshot =
    GraphQLObjectType('DashboardEventSnapshot', null)
      ..fields.addAll([
        field(
          'events',
          GraphQLListType(
            gqlTypeConstellationFieldEvent.nonNullable(),
          ).nonNullable(),
        ),
        field('totalUnread', graphQLInt.nonNullable()),
        field('openNew', graphQLInt.nonNullable()),
        field(
          'unreadRequestIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('selection', graphQLString.nonNullable()),
        field('continuation', graphQLString),
      ]);

GraphQLObjectType _dashboardRoster(String name, {required bool preview}) =>
    GraphQLObjectType(name, null)
      ..fields.addAll([
        if (preview) field('total', graphQLInt.nonNullable()),
        field(
          'people',
          GraphQLListType(
            gqlTypeBeaconHierarchyOwnerSummary.nonNullable(),
          ).nonNullable(),
        ),
        field('continuation', graphQLString),
      ]);

final gqlTypeDashboardResultHelpers = _dashboardRoster(
  'DashboardResultHelpers',
  preview: true,
);
final gqlTypeDashboardHelpersPage = _dashboardRoster(
  'DashboardHelpersPage',
  preview: false,
);

final gqlTypeDashboardResult = GraphQLObjectType('DashboardResult', null)
  ..fields.addAll([
    field('beaconId', graphQLString.nonNullable()),
    field('title', graphQLString.nonNullable()),
    field('closedAt', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('authorName', graphQLString.nonNullable()),
    field('authorImage', gqlTypeImagePublic),
    field('helpers', gqlTypeDashboardResultHelpers.nonNullable()),
  ]);

final gqlTypeDashboardFriendRequest =
    GraphQLObjectType('DashboardFriendRequest', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('title', graphQLString.nonNullable()),
        field('authorId', graphQLString.nonNullable()),
        field('authorName', graphQLString.nonNullable()),
        field('authorImageId', graphQLString),
      ]);
final gqlTypeDashboardFriend = GraphQLObjectType('DashboardFriend', null)
  ..fields.addAll([
    field('personId', graphQLString.nonNullable()),
    field('displayName', graphQLString.nonNullable()),
    field('avatarImageId', graphQLString),
    field('representative', gqlTypeDashboardFriendRequest.nonNullable()),
    field('additionalCount', graphQLInt.nonNullable()),
  ]);
final gqlTypeDashboardFriendsPage =
    GraphQLObjectType('DashboardFriendsPage', null)
      ..fields.addAll([
        field(
          'people',
          GraphQLListType(gqlTypeDashboardFriend.nonNullable()).nonNullable(),
        ),
        field('continuation', graphQLString),
      ]);
final gqlTypeDashboardFriendRequestsPage =
    GraphQLObjectType('DashboardFriendRequestsPage', null)
      ..fields.addAll([
        field(
          'requests',
          GraphQLListType(
            gqlTypeDashboardFriendRequest.nonNullable(),
          ).nonNullable(),
        ),
        field('continuation', graphQLString),
      ]);

final gqlTypeDashboardResultsPage =
    GraphQLObjectType('DashboardResultsPage', null)
      ..fields.addAll([
        field(
          'results',
          GraphQLListType(gqlTypeDashboardResult.nonNullable()).nonNullable(),
        ),
        field('continuation', graphQLString),
      ]);

final gqlTypeDashboardReadResult =
    GraphQLObjectType('DashboardReadResult', null)
      ..fields.addAll([
        field('receipt', graphQLString.nonNullable()),
        field('revision', graphQLInt.nonNullable()),
      ]);

/// Who was active where, and the start of the time slot (ISO 8601 UTC).
final gqlTypeConstellationActivityEvent =
    GraphQLObjectType(
        'ConstellationActivityEvent',
        null,
      )
      ..fields.addAll([
        field('personId', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('slot', graphQLString.nonNullable()),
      ]);

final gqlTypeConstellationActivity =
    GraphQLObjectType(
        'ConstellationActivity',
        null,
      )
      ..fields.addAll([
        field('asOf', graphQLString.nonNullable()),
        field(
          'events',
          GraphQLListType(
            gqlTypeConstellationActivityEvent.nonNullable(),
          ).nonNullable(),
        ),
      ]);

final gqlTypeConstellationAdmittedHelpers =
    GraphQLObjectType('ConstellationAdmittedHelpers', null)
      ..fields.addAll([
        field('total', graphQLInt.nonNullable()),
        field(
          'people',
          GraphQLListType(
            gqlTypeBeaconHierarchyOwnerSummary.nonNullable(),
          ).nonNullable(),
        ),
      ]);

/// Authorized request row in the constellation field.
final gqlTypeConstellationRequest =
    GraphQLObjectType(
        'ConstellationRequest',
        null,
      )
      ..fields.addAll([
        field('has_unread', graphQLBoolean),
        field('id', graphQLString.nonNullable()),
        field('authorId', graphQLString),
        field('title', graphQLString),
        field('status', graphQLInt),
        field('lastActivityAt', graphQLString),
        field('startAt', graphQLString),
        field('endAt', graphQLString),
        field('deadlineDate', graphQLString),
        field('addressLabel', graphQLString),
        field('hasCoordinates', graphQLBoolean),
        field('isMine', graphQLBoolean),
        field('viewerHasActiveHelpOffer', graphQLBoolean),
        field('viewerIsRoomParticipant', graphQLBoolean),
        field('viewerHasForwardEdge', graphQLBoolean),
        field('forwardedById', graphQLString),
        field('forwardedByName', graphQLString),
        field('admittedHelpers', gqlTypeConstellationAdmittedHelpers),
        field('helpOfferCount', graphQLInt),
        field(
          'pendingHelpOfferUserIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('viewerMuted', graphQLBoolean.nonNullable()),
        field('kind', graphQLInt),
        field('coverSource', graphQLInt),
        field('coverThumb', gqlTypeImagePublic),
        field('coverImage', gqlTypeImagePublic),
        field('heroIconId', graphQLString),
        field('heroColorId', graphQLString),
        field('pinState', graphQLString),
        field('parentBeaconId', graphQLString),
      ]);

final gqlEnumConstellationMemberWebState = enumTypeFromStrings(
  'ConstellationMemberWebState',
  const ['FORWARDED', 'INSIDE'],
);

final gqlTypeConstellationPost =
    GraphQLObjectType(
        'ConstellationPost',
        null,
      )
      ..fields.addAll([
        field('has_unread', graphQLBoolean.nonNullable()),
        field('id', graphQLString.nonNullable()),
        field('authorId', graphQLString.nonNullable()),
        field('lastActivityAt', graphQLString.nonNullable()),
        field('expiresAt', graphQLString),
        field('status', graphQLInt.nonNullable()),
        field('rootExcerpt', graphQLString.nonNullable()),
        field('coverThumb', gqlTypeImagePublic),
        field('isPinned', graphQLBoolean.nonNullable()),
        field('hiddenReachCount', graphQLInt.nonNullable()),
      ]);

final gqlTypeConstellationMemberWeb =
    GraphQLObjectType(
        'ConstellationMemberWeb',
        null,
      )
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('personId', graphQLString.nonNullable()),
        field('state', gqlEnumConstellationMemberWebState.nonNullable()),
      ]);

final gqlEnumConstellationProjection = enumTypeFromStrings(
  'ConstellationProjection',
  const ['FULL', 'ANCHORS'],
);

final gqlEnumConstellationAnchorTargetKind = enumTypeFromStrings(
  'ConstellationAnchorTargetKind',
  const ['PERSON', 'BEACON', 'PHANTOM'],
);

final gqlTypeConstellationAnchor =
    GraphQLObjectType(
        'ConstellationAnchor',
        null,
      )
      ..fields.addAll([
        field(
          'targetKind',
          gqlEnumConstellationAnchorTargetKind.nonNullable(),
        ),
        field('targetId', graphQLString.nonNullable()),
        field('xUnits', graphQLFloat.nonNullable()),
        field('yUnits', graphQLFloat.nonNullable()),
        field('coordinateSpaceVersion', graphQLInt.nonNullable()),
        field('revision', graphQLString.nonNullable()),
        field('placedAt', graphQLString.nonNullable()),
      ]);

final gqlTypeConstellationAnchorProjection =
    GraphQLObjectType(
        'ConstellationAnchorProjection',
        null,
      )
      ..fields.addAll([
        field('revision', graphQLString.nonNullable()),
        field(
          'anchors',
          GraphQLListType(
            gqlTypeConstellationAnchor.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'pinnedPeers',
          GraphQLListType(gqlTypeConstellationPeer.nonNullable()).nonNullable(),
        ),
        field(
          'pinnedRequests',
          GraphQLListType(
            gqlTypeConstellationRequest.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'supportPeers',
          GraphQLListType(gqlTypeConstellationPeer.nonNullable()).nonNullable(),
        ),
        field(
          'supportEdges',
          GraphQLListType(gqlTypeConstellationEdge.nonNullable()).nonNullable(),
        ),
        field(
          'serverFilteredBeaconIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('serverFilteredBeaconCount', graphQLInt.nonNullable()),
      ]);

final gqlEnumConstellationAnchorOpKind = enumTypeFromStrings(
  'ConstellationAnchorOpKind',
  const ['UPSERT', 'DELETE'],
);

final gqlEnumConstellationAnchorOpStatus = enumTypeFromStrings(
  'ConstellationAnchorOpStatus',
  const ['OK', 'REJECTED'],
);

final gqlInputConstellationAnchorPosition = GraphQLInputObjectType(
  'ConstellationAnchorPositionInput',
  inputFields: [
    GraphQLInputObjectField('xUnits', graphQLFloatInput.nonNullable()),
    GraphQLInputObjectField('yUnits', graphQLFloatInput.nonNullable()),
    GraphQLInputObjectField('coordinateSpaceVersion', graphQLInt.nonNullable()),
  ],
);

/// `position` is optional at the schema level so a missing UPSERT position
/// surfaces as a typed ConstellationException, not a coercion error.
final gqlInputConstellationAnchorOp = GraphQLInputObjectType(
  'ConstellationAnchorOpInput',
  inputFields: [
    GraphQLInputObjectField('clientOpId', graphQLString.nonNullable()),
    GraphQLInputObjectField(
      'kind',
      gqlEnumConstellationAnchorOpKind.nonNullable(),
    ),
    GraphQLInputObjectField(
      'targetKind',
      gqlEnumConstellationAnchorTargetKind.nonNullable(),
    ),
    GraphQLInputObjectField('targetId', graphQLString.nonNullable()),
    GraphQLInputObjectField('position', gqlInputConstellationAnchorPosition),
    GraphQLInputObjectField('ifRevision', graphQLString),
    // The account anchor revision the client held when the user made the
    // write; below the reset watermark it is rejected as `reset` (#251).
    GraphQLInputObjectField('baseRevision', graphQLString),
  ],
);

final gqlTypeConstellationAnchorOpResult =
    GraphQLObjectType(
        'ConstellationAnchorOpResult',
        null,
      )
      ..fields.addAll([
        field('clientOpId', graphQLString.nonNullable()),
        field(
          'status',
          gqlEnumConstellationAnchorOpStatus.nonNullable(),
        ),
        field('reason', graphQLString),
        field('resultingTargetRevision', graphQLString),
        field('anchor', gqlTypeConstellationAnchor),
        field('replayed', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeConstellationAnchorsApplyResult =
    GraphQLObjectType(
        'ConstellationAnchorsApplyResult',
        null,
      )
      ..fields.addAll([
        field('beforeRevision', graphQLString.nonNullable()),
        field('afterRevision', graphQLString.nonNullable()),
        field(
          'results',
          GraphQLListType(
            gqlTypeConstellationAnchorOpResult.nonNullable(),
          ).nonNullable(),
        ),
      ]);

/// Outcome of «Сбросить позиции» (#251): every anchor of the viewer removed.
final gqlTypeConstellationAnchorsResetResult =
    GraphQLObjectType(
        'ConstellationAnchorsResetResult',
        null,
      )
      ..fields.addAll([
        field('beforeRevision', graphQLString.nonNullable()),
        field('afterRevision', graphQLString.nonNullable()),
        field('clearedCount', graphQLInt.nonNullable()),
        field('replayed', graphQLBoolean.nonNullable()),
      ]);

/// A saved coordinate independent of a live anchor's revision.
final gqlTypeConstellationLayoutSnapshotAnchor =
    GraphQLObjectType('ConstellationLayoutSnapshotAnchor', null)
      ..fields.addAll([
        field('targetKind', gqlEnumConstellationAnchorTargetKind.nonNullable()),
        field('targetId', graphQLString.nonNullable()),
        field('xUnits', graphQLFloat.nonNullable()),
        field('yUnits', graphQLFloat.nonNullable()),
        field('coordinateSpaceVersion', graphQLInt.nonNullable()),
      ]);

final gqlTypeConstellationLayoutSnapshotMagnet =
    GraphQLObjectType('ConstellationLayoutSnapshotMagnet', null)
      ..fields.addAll([
        field('tagId', graphQLString.nonNullable()),
        field('xUnits', graphQLFloat.nonNullable()),
        field('yUnits', graphQLFloat.nonNullable()),
      ]);

/// A saved Field layout of the JWT viewer, including its anchors; `kind` and
/// `reason` are the stored enum indexes.
final gqlTypeConstellationLayoutSnapshot =
    GraphQLObjectType('ConstellationLayoutSnapshot', null)
      ..fields.addAll([
        field(
          'anchors',
          GraphQLListType(
            gqlTypeConstellationLayoutSnapshotAnchor.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'magnets',
          GraphQLListType(
            gqlTypeConstellationLayoutSnapshotMagnet.nonNullable(),
          ).nonNullable(),
        ),
        field('id', graphQLString.nonNullable()),
        field('kind', graphQLInt.nonNullable()),
        field('reason', graphQLInt.nonNullable()),
        field('anchorCount', graphQLInt.nonNullable()),
        field('createdAt', graphQLString.nonNullable()),
      ]);

/// A tag magnet of the JWT viewer; `revision` counts its moves.
final gqlTypeConstellationTagMagnet =
    GraphQLObjectType('ConstellationTagMagnet', null)
      ..fields.addAll([
        field('tagId', graphQLString.nonNullable()),
        field('xUnits', graphQLFloat.nonNullable()),
        field('yUnits', graphQLFloat.nonNullable()),
        field('revision', graphQLInt.nonNullable()),
      ]);

final gqlTypeConstellationLinkHint =
    GraphQLObjectType('ConstellationLinkHint', null)
      ..fields.addAll([
        field('phantomId', graphQLString.nonNullable()),
        field('userId', graphQLString.nonNullable()),
      ]);

final gqlTypePhantomRemovalRequest =
    GraphQLObjectType('PhantomRemovalRequest', null)
      ..fields.addAll([
        field('askerId', graphQLString.nonNullable()),
        field('askerDisplayName', graphQLString.nonNullable()),
      ]);

final gqlTypeConstellationPhantom =
    GraphQLObjectType('ConstellationPhantom', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('ownerId', graphQLString),
        field('removalRequested', graphQLBoolean.nonNullable()),
        field('pendingLinkUserId', graphQLString),
        field(
          'removalRequests',
          GraphQLListType(
            gqlTypePhantomRemovalRequest.nonNullable(),
          ).nonNullable(),
        ),
        field('displayName', graphQLString.nonNullable()),
        field('emails', GraphQLListType(graphQLString.nonNullable())),
        field('phones', GraphQLListType(graphQLString.nonNullable())),
        field('emoji', graphQLString),
        field('hasPrivateAvatar', graphQLBoolean.nonNullable()),
        field('privateAvatarObjectKey', graphQLString),
        field(
          'ownTagIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field('pinState', graphQLString),
        field('inviteState', graphQLString.nonNullable()),
        field('inviteCreatedAt', graphQLString),
        field('createdAt', graphQLString.nonNullable()),
      ]);

final gqlTypeConstellationPhantomVisibleOwner =
    GraphQLObjectType('ConstellationPhantomVisibleOwner', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
      ]);

final gqlTypeConstellationPhantomAttribution =
    GraphQLObjectType('ConstellationPhantomAttribution', null)
      ..fields.addAll([
        field(
          'visibleOwners',
          GraphQLListType(
            gqlTypeConstellationPhantomVisibleOwner.nonNullable(),
          ).nonNullable(),
        ),
        field('otherOwnerCount', graphQLInt.nonNullable()),
      ]);

final gqlTypeConstellationForeignPhantom =
    GraphQLObjectType('ConstellationForeignPhantom', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
        field(
          'attribution',
          gqlTypeConstellationPhantomAttribution.nonNullable(),
        ),
      ]);

final gqlTypePhantomTie = GraphQLObjectType('PhantomTie', null)
  ..fields.addAll([
    field('isMine', graphQLBoolean.nonNullable()),
    field('id', graphQLString.nonNullable()),
    field('fromId', graphQLString.nonNullable()),
    field('toId', graphQLString.nonNullable()),
    field('kind', graphQLString.nonNullable()),
  ]);

/// Full constellation field snapshot for the JWT viewer.
final gqlTypeConstellationField =
    GraphQLObjectType(
        'ConstellationField',
        null,
      )
      ..fields.addAll([
        field('loadedAt', graphQLString.nonNullable()),
        field('context', graphQLString.nonNullable()),
        field(
          'peers',
          GraphQLListType(gqlTypeConstellationPeer.nonNullable()).nonNullable(),
        ),
        field(
          'edges',
          GraphQLListType(gqlTypeConstellationEdge.nonNullable()).nonNullable(),
        ),
        field(
          'requests',
          GraphQLListType(
            gqlTypeConstellationRequest.nonNullable(),
          ).nonNullable(),
        ),
        field('peersCapped', graphQLBoolean.nonNullable()),
        field('requestsCapped', graphQLBoolean.nonNullable()),
        field(
          'linkHints',
          GraphQLListType(
            gqlTypeConstellationLinkHint.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'phantoms',
          GraphQLListType(
            gqlTypeConstellationPhantom.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'foreignPhantoms',
          GraphQLListType(
            gqlTypeConstellationForeignPhantom.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'ties',
          GraphQLListType(gqlTypePhantomTie.nonNullable()).nonNullable(),
        ),
        // Everyone the viewer trusts directly (#246), each with a node in
        // `peers`; never capped. Empty in an ANCHORS read.
        field(
          'directContactIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
        field(
          'posts',
          GraphQLListType(gqlTypeConstellationPost.nonNullable()).nonNullable(),
        ),
        field(
          'memberWebs',
          GraphQLListType(
            gqlTypeConstellationMemberWeb.nonNullable(),
          ).nonNullable(),
        ),
        field(
          'anchorProjection',
          gqlTypeConstellationAnchorProjection.nonNullable(),
        ),
      ]);

/// Return type for `userUpdate` / remote-schema mutations (minimal).
final gqlTypeProfile = GraphQLObjectType('User', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('handle', graphQLString),
  ]);

/// Matches Hasura `mutual_score` for `UserModel.scores { src_score, dst_score }`.
final gqlTypeMutualScore = GraphQLObjectType('mutual_score', null)
  ..fields.addAll([
    field('src_score', graphQLFloat),
    field('dst_score', graphQLFloat),
  ]);

/// Matches Hasura `image` table shape for `UserModel.image`.
final gqlTypeImagePublic = GraphQLObjectType('image', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('hash', graphQLString.nonNullable()),
    field('height', graphQLInt.nonNullable()),
    field('width', graphQLInt.nonNullable()),
    field('author_id', graphQLString.nonNullable()),
    // Use built-in `Date` scalar so graphql_server2 introspection lists it
    // (custom `timestamptz` name is not merged into __Schema.types; Hasura
    // then fails: "Could not find type timestamptz"). Ferry maps `Date` → DateTime.
    // Resolver maps for nested `image` must use Dart DateTime here — not
    // toIso8601String(); graphql_schema2 validates before JSON serialization.
    field('created_at', graphQLDate.nonNullable()),
  ]);

/// Matches Hasura `user_presence` for `UserModel.user_presence` on merged `v2_user`.
final gqlTypeUserPresence = GraphQLObjectType('user_presence', null)
  ..fields.addAll([
    field('last_seen_at', graphQLString.nonNullable()),
    field('status', graphQLInt.nonNullable()),
  ]);

/// Matches Hasura `user_availability` for `UserModel.user_availability` on merged `v2_user`.
final gqlTypeUserAvailability = GraphQLObjectType('user_availability', null)
  ..fields.addAll([
    field('is_limited', graphQLBoolean.nonNullable()),
    field('resume_on', graphQLString),
  ]);

/// Why `forwardCandidates` lists a person, strongest reason first.
final gqlEnumForwardReachKind = enumTypeFromStrings(
  'ForwardReachKind',
  const ['direct', 'via_connection', 'shared_request', 'wider'],
);

/// A direct connection of the viewer who trusts the suggested person.
final gqlTypeForwardReachVoucher =
    GraphQLObjectType('ForwardReachVoucher', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
        field('image', gqlTypeImagePublic),
      ]);

/// Reach explanation on `forwardCandidates` rows; null on other `user` rows.
final gqlTypeForwardReach = GraphQLObjectType('ForwardReach', null)
  ..fields.addAll([
    field('kind', gqlEnumForwardReachKind.nonNullable()),
    field(
      'via',
      GraphQLListType(gqlTypeForwardReachVoucher.nonNullable()).nonNullable(),
    ),
    field('via_count', graphQLInt.nonNullable()),
    field('shared_request_id', graphQLString),
    field('shared_request_title', graphQLString),
  ]);

/// Matches Hasura `user` table shape for `invitationById.issuer` / `UserModel`.
final gqlTypeUserPublic = GraphQLObjectType('user', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('displayName', graphQLString.nonNullable()),
    field('handle', graphQLString),
    field('description', graphQLString.nonNullable()),
    field('my_vote', graphQLInt),
    field('is_mutual_friend', graphQLBoolean.nonNullable()),
    field('trusts_viewer', graphQLBoolean.nonNullable()),
    field('shares_active_context', graphQLBoolean),
    field('mutual_since', graphQLDate),
    field('forward_reach', gqlTypeForwardReach),
    field('unanswered_request_count', graphQLInt),
    field('image', gqlTypeImagePublic),
    field(
      'scores',
      GraphQLListType(gqlTypeMutualScore.nonNullable()),
    ),
    field('user_presence', gqlTypeUserPresence),
    field('user_availability', gqlTypeUserAvailability),
  ]);

final gqlTypeInvitation = GraphQLObjectType('Invitation', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('issuer_id', graphQLString.nonNullable()),
    field('invited_id', graphQLString),
    field('beacon_id', graphQLString),
    // Issuer's private name for the invitee; nullable for legacy rows.
    field('addressee_name', graphQLString),
    field('phantom_id', graphQLString),
    field('created_at', graphQLString.nonNullable()),
    field('updated_at', graphQLString.nonNullable()),
    field('issuer', gqlTypeUserPublic.nonNullable()),
  ]);

final gqlTypeInviteGenealogyNode =
    GraphQLObjectType('InviteGenealogyNode', null)
      ..fields.addAll([
        field('node_key', graphQLString.nonNullable()),
        field('user', gqlTypeUserPublic),
        field('deleted_at', graphQLString),
        field('user_created_at', graphQLString),
      ]);

final gqlTypeInviteGenealogyEdge =
    GraphQLObjectType('InviteGenealogyEdge', null)
      ..fields.addAll([
        field('ancestor_node_key', graphQLString.nonNullable()),
        field('descendant_node_key', graphQLString.nonNullable()),
        field('ancestor_user_created_at', graphQLString.nonNullable()),
        field('descendant_user_created_at', graphQLString.nonNullable()),
        field('created_at', graphQLString.nonNullable()),
      ]);

final gqlTypeInviteGenealogy = GraphQLObjectType('InviteGenealogy', null)
  ..fields.addAll([
    field('viewer_node_key', graphQLString.nonNullable()),
    field('target_node_key', graphQLString),
    field('common_ancestor_node_key', graphQLString),
    field(
      'nodes',
      GraphQLListType(gqlTypeInviteGenealogyNode.nonNullable()),
    ),
    field(
      'edges',
      GraphQLListType(gqlTypeInviteGenealogyEdge.nonNullable()),
    ),
  ]);

final gqlTypeInviteGenealogyChildrenPage =
    GraphQLObjectType('InviteGenealogyChildrenPage', null)
      ..fields.addAll([
        field(
          'nodes',
          GraphQLListType(gqlTypeInviteGenealogyNode.nonNullable()),
        ),
        field(
          'edges',
          GraphQLListType(gqlTypeInviteGenealogyEdge.nonNullable()),
        ),
      ]);

final gqlTypeInviteGenealogyChildCount =
    GraphQLObjectType('InviteGenealogyChildCount', null)
      ..fields.addAll([
        field('node_key', graphQLString.nonNullable()),
        field('total_children', graphQLInt.nonNullable()),
      ]);

/// Per-viewer private contact name (subjective profiles). Viewer-scoped:
/// only ever returned for the authenticated caller as viewer.
final gqlTypePersonNoteSection = GraphQLObjectType('PersonNoteSection', null)
  ..fields.addAll([
    field('body', graphQLString.nonNullable()),
    field('subjectPhantomId', graphQLString),
    field('phantomName', graphQLString),
  ]);

final gqlTypePersonNoteSubject = GraphQLObjectType('PersonNoteSubject', null)
  ..fields.addAll([
    field('subjectUserId', graphQLString),
    field('subjectPhantomId', graphQLString),
  ]);

final gqlTypeUserContact = GraphQLObjectType('UserContact', null)
  ..fields.addAll([
    field('subjectId', graphQLString.nonNullable()),
    field('contactName', graphQLString.nonNullable()),
    field('updatedAt', graphQLString.nonNullable()),
  ]);

/// Direct block intent row for `myBlocks` (blocked profile + cascade metadata).
final gqlTypeBlockIntent = GraphQLObjectType('BlockIntent', null)
  ..fields.addAll([
    field('blocked', gqlTypeUserPublic.nonNullable()),
    field('cascadeMode', graphQLInt.nonNullable()),
    field('inheritedCount', graphQLInt.nonNullable()),
    field('cascadeCapped', graphQLBoolean.nonNullable()),
    field('cascadePending', graphQLBoolean.nonNullable()),
  ]);

/// Pre-block impact preview for `blockPreview`.
final gqlTypeBlockPreview = GraphQLObjectType('BlockPreview', null)
  ..fields.addAll([
    field('cascadeCandidateCount', graphQLInt.nonNullable()),
    field('cascadeCapped', graphQLBoolean.nonNullable()),
    field('openCommitmentCount', graphQLInt.nonNullable()),
    field('willWithdrawEdge', graphQLBoolean.nonNullable()),
  ]);

/// `beaconCancel` result.
final gqlTypeBeaconCancelResult =
    GraphQLObjectType(
        'BeaconCancelResult',
        null,
      )
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('status', graphQLInt.nonNullable()),
      ]);

/// Result of coordination/status mutations (V2).
final gqlTypeBeaconStatusResult =
    GraphQLObjectType(
        'BeaconStatusResult',
        null,
      )
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('statusChangedAt', graphQLString),
      ]);

/// Server-derived display projection per beacon (V2).
final gqlTypeBeaconDisplayStatus =
    GraphQLObjectType(
        'BeaconDisplayStatus',
        null,
      )
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('phase', graphQLString.nonNullable()),
        field('suggestedAction', graphQLString.nonNullable()),
        field('slot2Kind', graphQLString.nonNullable()),
        field('tier', graphQLString.nonNullable()),
        field('reviewClosesAt', graphQLString),
        field('lastActivityAt', graphQLString),
        field('lifecycleEndedAt', graphQLString),
        field('canCancel', graphQLBoolean.nonNullable()),
        field('canDelete', graphQLBoolean.nonNullable()),
        field('everAcknowledgedCommitterCount', graphQLInt.nonNullable()),
      ]);

/// Result of `setCoordinationResponse` (V2) — legacy name retained for compat.
final gqlTypeCoordinationStatusResult = gqlTypeBeaconStatusResult;

/// One help offer row with optional author coordination response (V2).
final gqlTypeHelpOfferWithCoordinationRow =
    GraphQLObjectType(
        'HelpOfferWithCoordinationRow',
        null,
      )
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('userId', graphQLString.nonNullable()),
        field('message', graphQLString.nonNullable()),
        field('roleLabel', graphQLString),
        field('status', graphQLInt.nonNullable()),
        field('withdrawReason', graphQLString),
        field('createdAt', graphQLString.nonNullable()),
        field('updatedAt', graphQLString.nonNullable()),
        field('responseType', graphQLInt),
        field('responseUpdatedAt', graphQLString),
        field('responseAuthorUserId', graphQLString),
        field('roomAccess', graphQLInt),
        field('admissionAction', graphQLInt),
        field('lastDeclineReason', graphQLString),
        field('lastRemoveReason', graphQLString),
        field('authorSeenAt', graphQLString),
        field('backupDecisionPending', graphQLBoolean),
        // Helper's own last edit (#361); null when never edited.
        field('editedAt', graphQLString),
        field('stakeState', graphQLInt.nonNullable()),
        field('offerKind', graphQLInt.nonNullable()),
        field('isDirectAuthorForward', graphQLBoolean.nonNullable()),
        field('user', gqlTypeUserPublic.nonNullable()),
      ]);

final gqlTypePersonFriendContext =
    GraphQLObjectType('v2_PersonFriendContext', null)
      ..fields.addAll([
        field('subjectId', graphQLString.nonNullable()),
        field('activeForwardsToCount', graphQLInt.nonNullable()),
        field('coInvolvedBeaconsCount', graphQLInt.nonNullable()),
      ]);

final gqlTypePersonSharedContext =
    GraphQLObjectType('PersonSharedContext', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('title', graphQLString.nonNullable()),
      ]);

final gqlTypeInviteSeedPromptState =
    GraphQLObjectType('v2_InviteSeedPromptState', null)
      ..fields.addAll([
        field('inviterUserId', graphQLString.nonNullable()),
        field('inviteeUserId', graphQLString.nonNullable()),
        field('state', graphQLString.nonNullable()),
      ]);

/// `coordination_item` row projection (V2).
final gqlTypeCoordinationItemRow =
    GraphQLObjectType('CoordinationItemRow', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('kind', graphQLInt.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('title', graphQLString.nonNullable()),
        field('body', graphQLString.nonNullable()),
        field('creatorId', graphQLString.nonNullable()),
        field('targetPersonId', graphQLString),
        field('acceptedById', graphQLString),
        field('targetItemId', graphQLString),
        field('targetMessageId', graphQLString),
        field('linkedMessageId', graphQLString),
        field('linkedParentItemId', graphQLString),
        field('ordering', graphQLInt.nonNullable()),
        field('createdAt', graphQLString.nonNullable()),
        field('updatedAt', graphQLString.nonNullable()),
        field('resolvedAt', graphQLString),
        field('cancelledAt', graphQLString),
        field('staleAt', graphQLString),
        field('lastRemindedAt', graphQLString),
        field('staleAfterDays', graphQLInt),
        field('source', graphQLInt.nonNullable()),
        field('published', graphQLBoolean.nonNullable()),
        field('messageCount', graphQLInt.nonNullable()),
        field('unreadCount', graphQLInt.nonNullable()),
        field('lastSeenAt', graphQLString),
      ]);

/// Per-beacon responsibility counts for the YOU line.
final gqlTypeCoordinationResponsibilityBatchRow =
    GraphQLObjectType('CoordinationResponsibilityBatchRow', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('askOpen', graphQLInt.nonNullable()),
        field('askNew', graphQLInt.nonNullable()),
        field('promiseOpen', graphQLInt.nonNullable()),
        field('promiseNew', graphQLInt.nonNullable()),
        field('blockerOpen', graphQLInt.nonNullable()),
        field('blockerNew', graphQLInt.nonNullable()),
        field('othersOpenCount', graphQLInt.nonNullable()),
      ]);

/// Result of marking beacon coordination items as seen (YOU line watermark).
final gqlTypeBeaconItemsSeenResult =
    GraphQLObjectType('BeaconItemsSeenResult', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('seenAt', graphQLString.nonNullable()),
      ]);

/// Last-message preview for a thread list row (single object, never a union).
final gqlTypeThreadMessagePreview =
    GraphQLObjectType('ThreadMessagePreview', null)
      ..fields.addAll([
        field('kind', graphQLInt.nonNullable()),
        field('excerpt', graphQLString),
        field('hasAttachment', graphQLBoolean.nonNullable()),
        field('joinedUserId', graphQLString),
        field('admissionReason', graphQLString),
        field('linkedItemId', graphQLString),
        field('linkedEventKind', graphQLInt),
        field('itemKind', graphQLInt),
        field('itemTitle', graphQLString),
        field('pollTitle', graphQLString),
        field('factTitle', graphQLString),
        field('factVisibility', graphQLInt),
        field('factCount', graphQLInt),
      ]);

/// One row in the beacon thread list (General or item thread).
final gqlTypeBeaconThreadRow = GraphQLObjectType('BeaconThreadRow', null)
  ..fields.addAll([
    field('threadId', graphQLString.nonNullable()),
    field('threadKind', graphQLString.nonNullable()),
    field('unreadCount', graphQLInt.nonNullable()),
    field('messageCount', graphQLInt.nonNullable()),
    field('lastSeenAt', graphQLString),
    field('lastMessageAt', graphQLString),
    field('lastMessageAuthorId', graphQLString),
    field('lastMessagePreview', gqlTypeThreadMessagePreview),
  ]);

final gqlTypeMyWorkLastActivityEventRow =
    GraphQLObjectType('MyWorkLastActivityEventRow', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('id', graphQLString),
        field('type', graphQLInt),
        field('actorId', graphQLString),
        field('actorTitle', graphQLString),
        field('actorImageId', graphQLString),
        field('createdAt', graphQLString),
        field('diffJson', graphQLString),
      ]);

final gqlTypeBeaconLineageSuggestion =
    GraphQLObjectType('BeaconLineageSuggestion', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('group', graphQLString.nonNullable()),
        field('reasonCode', graphQLString.nonNullable()),
        field('reasonArg', graphQLString),
        field('autoSelect', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeBeaconLineageForwardSuggestions =
    GraphQLObjectType('BeaconLineageForwardSuggestions', null)
      ..fields.addAll([
        field('sourceBeaconId', graphQLString.nonNullable()),
        field('rootBeaconId', graphQLString.nonNullable()),
        field('suggestedNote', graphQLString.nonNullable()),
        field(
          'suggestions',
          GraphQLListType(
            gqlTypeBeaconLineageSuggestion.nonNullable(),
          ).nonNullable(),
        ),
      ]);

final gqlTypeBeaconHierarchyOwnerSummary =
    GraphQLObjectType('BeaconHierarchyOwnerSummary', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
        field('avatarImageId', graphQLString),
      ]);

final gqlTypeBeaconHierarchySummary =
    GraphQLObjectType('BeaconHierarchySummary', null)
      ..fields.addAll([
        field('beaconId', graphQLString.nonNullable()),
        field('title', graphQLString),
        field('description', graphQLString),
        field('owner', gqlTypeBeaconHierarchyOwnerSummary),
        field('status', graphQLInt.nonNullable()),
        field('publishedAt', graphQLString.nonNullable()),
        field('statusChangedAt', graphQLString),
        field('isTombstone', graphQLBoolean.nonNullable()),
        field('coverSource', graphQLInt.nonNullable()),
        field('coverImageId', graphQLString),
        field('coverThumbImageId', graphQLString),
        field('heroIconId', graphQLString),
        field('heroColorId', graphQLString),
        field(
          'admittedHelperPreviews',
          GraphQLListType(
            gqlTypeBeaconHierarchyOwnerSummary.nonNullable(),
          ).nonNullable(),
        ),
        field('admittedHelperCount', graphQLInt.nonNullable()),
      ]);

final gqlTypeBeaconHierarchyPage =
    GraphQLObjectType('BeaconHierarchyPage', null)
      ..fields.addAll([
        field(
          'summaries',
          GraphQLListType(
            gqlTypeBeaconHierarchySummary.nonNullable(),
          ).nonNullable(),
        ),
        field('nextCursor', graphQLString),
      ]);

final gqlTypeBeaconHierarchyCapabilities =
    GraphQLObjectType('BeaconHierarchyCapabilities', null)
      ..fields.addAll([
        field('canListChildren', graphQLBoolean.nonNullable()),
        field('canCreateChild', graphQLBoolean.nonNullable()),
        field('denialCode', graphQLString),
      ]);

final gqlTypeBeaconParentReference =
    GraphQLObjectType('BeaconParentReference', null)
      ..fields.addAll([
        field('state', graphQLString.nonNullable()),
        field('beaconId', graphQLString),
        field('title', graphQLString),
        field('isPost', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeBeaconPromotionSource =
    GraphQLObjectType('BeaconPromotionSource', null)
      ..fields.addAll([
        field('sourceBeaconId', graphQLString.nonNullable()),
        field('sourceMessageId', graphQLString.nonNullable()),
        field('textPreview', graphQLString.nonNullable()),
        field('author', gqlTypeBeaconHierarchyOwnerSummary.nonNullable()),
      ]);

final gqlTypeBeaconChildCreateResult =
    GraphQLObjectType('BeaconChildCreateResult', null)
      ..fields.addAll([
        field('outcome', graphQLString.nonNullable()),
        field('beaconId', graphQLString),
        field('beacon', gqlTypeBeacon),
      ]);

/// Result of a debug FCM test push to all registered devices.
final gqlTypeFcmTestSendResult = GraphQLObjectType('FcmTestSendResult', null)
  ..fields.addAll([
    field('ok', graphQLBoolean.nonNullable()),
    field('devices', graphQLInt.nonNullable()),
    field('sent', graphQLInt.nonNullable()),
    field('mock', graphQLBoolean.nonNullable()),
    field('reason', graphQLString),
  ]);

/// Result of a debug email test send to the verified primary email.
final gqlTypeEmailTestSendResult =
    GraphQLObjectType('EmailTestSendResult', null)
      ..fields.addAll([
        field('ok', graphQLBoolean.nonNullable()),
        field('mock', graphQLBoolean.nonNullable()),
        field('reason', graphQLString),
      ]);

/// Result of repairing user-scoped counter projections and coordination rows.
final gqlTypeUserRecalculateBookkeepingResult =
    GraphQLObjectType('UserRecalculateBookkeepingResult', null)
      ..fields.addAll([
        field('coordinationRepairedCount', graphQLInt.nonNullable()),
        field('inboxRowsRepairedCount', graphQLInt.nonNullable()),
        field('inboxRowsInsertedCount', graphQLInt.nonNullable()),
        field(
          'affectedBeaconIds',
          GraphQLListType(graphQLString.nonNullable()).nonNullable(),
        ),
      ]);

// Episode closure (A16, Arch §7). Field allowlists are fixed here: no type
// carries another user's support, commit, split value, share or result.

final gqlEnumClosureOutcome = enumTypeFromStrings(
  'ClosureOutcome',
  const ['done', 'notDone', 'cantJudge'],
);

final gqlEnumClosureBand = enumTypeFromStrings(
  'ClosureBand',
  const ['raised', 'asIfSilent', 'lowered', 'none'],
);

final gqlEnumClosureDraftFlag = enumTypeFromStrings(
  'ClosureDraftFlag',
  const ['none', 'notCounted', 'lastEditNotCounted'],
);

final gqlEnumClosureRole = enumTypeFromStrings(
  'ClosureRole',
  const ['author', 'voter', 'member'],
);

final gqlInputRoomBatonCandidate = GraphQLInputObjectType(
  'RoomBatonCandidateInput',
  inputFields: [
    GraphQLInputObjectField('userId', graphQLString.nonNullable()),
    GraphQLInputObjectField('tier', graphQLInt.nonNullable()),
  ],
);

final gqlInputClosureSplitEntry = GraphQLInputObjectType(
  'ClosureSplitEntryInput',
  inputFields: [
    GraphQLInputObjectField('helperId', graphQLString.nonNullable()),
    GraphQLInputObjectField('pct', graphQLInt.nonNullable()),
  ],
);

final gqlTypeClosureMember =
    GraphQLObjectType(
        'ClosureMember',
        null,
      )
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString),
        field('avatarId', graphQLString),
        field('offerText', graphQLString),
        field('notInRequest', graphQLBoolean.nonNullable()),
        // Author only: `voluntary` | `removed`.
        field('departure', graphQLString),
      ]);

final gqlTypeClosureOutcomeEntry =
    GraphQLObjectType(
        'ClosureOutcomeEntry',
        null,
      )
      ..fields.addAll([
        field('helperId', graphQLString.nonNullable()),
        field('outcome', gqlEnumClosureOutcome.nonNullable()),
      ]);

final gqlTypeClosureSplitEntry =
    GraphQLObjectType(
        'ClosureSplitEntry',
        null,
      )
      ..fields.addAll([
        field('helperId', graphQLString.nonNullable()),
        field('pct', graphQLInt.nonNullable()),
      ]);

final gqlTypeClosureState =
    GraphQLObjectType(
        'ClosureState',
        null,
      )
      ..fields.addAll([
        field('epoch', graphQLInt.nonNullable()),
        field('status', graphQLInt.nonNullable()),
        field('role', gqlEnumClosureRole.nonNullable()),
        field(
          'members',
          GraphQLListType(gqlTypeClosureMember.nonNullable()).nonNullable(),
        ),
        field(
          'outcomes',
          GraphQLListType(gqlTypeClosureOutcomeEntry.nonNullable()),
        ),
        field(
          'split',
          GraphQLListType(gqlTypeClosureSplitEntry.nonNullable()),
        ),
        field('mySupport', GraphQLListType(graphQLString.nonNullable())),
        field('inCalcText', graphQLString),
        field('myMarks', GraphQLListType(graphQLString.nonNullable())),
        field('closesAt', graphQLString.nonNullable()),
        field('earlyCloseAt', graphQLString),
        field('canCloseNow', graphQLBoolean),
        field('canReopen', graphQLBoolean),
        field('extensionsUsed', graphQLInt),
        field('story', graphQLString),
      ]);

final gqlTypeClosureResult =
    GraphQLObjectType(
        'ClosureResult',
        null,
      )
      ..fields.addAll([
        field('outcome', gqlEnumClosureOutcome.nonNullable()),
        field('band', gqlEnumClosureBand.nonNullable()),
        field('draftFlag', gqlEnumClosureDraftFlag.nonNullable()),
        field('marks', GraphQLListType(graphQLString.nonNullable())),
        field('story', graphQLString),
        field('unjudgedLeaver', graphQLBoolean.nonNullable()),
      ]);

final gqlTypeClosureToggleResult = GraphQLObjectType(
  'ClosureToggleResult',
  null,
)..fields.add(field('released', graphQLString));

/// Open or closed Post conversation preview for the authenticated viewer.
final gqlTypePostParticipantPreview =
    GraphQLObjectType('PostParticipantPreview', null)
      ..fields.addAll([
        field('id', graphQLString.nonNullable()),
        field('displayName', graphQLString.nonNullable()),
        field('avatar', graphQLString.nonNullable()),
      ]);

final gqlTypePostSummary = GraphQLObjectType('PostSummary', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('authorName', graphQLString.nonNullable()),
    field('authorAvatar', graphQLString.nonNullable()),
    field('forwardedById', graphQLString),
    field('forwardedByName', graphQLString),
    field('rootImageUrl', graphQLString),
    field(
      'rootImageUrls',
      GraphQLListType(graphQLString.nonNullable()).nonNullable(),
    ),
    field('rootImageCount', graphQLInt.nonNullable()),
    field('rootExcerpt', graphQLString),
    field('lastMessageExcerpt', graphQLString),
    field('lastMessageIsRoot', graphQLBoolean.nonNullable()),
    field('lastMessageAt', graphQLString),
    field('lastActivityAt', graphQLString),
    field('pinnedAt', graphQLString),
    field('mutedUntil', graphQLString),
    field('mutedForever', graphQLBoolean.nonNullable()),
    field('unreadCount', graphQLInt.nonNullable()),
    field('replyCount', graphQLInt),
    field('participantCount', graphQLInt.nonNullable()),
    field('notOpenedCount', graphQLInt.nonNullable()),
    field('myDeclinedForwardCount', graphQLInt.nonNullable()),
    field(
      'previewParticipants',
      GraphQLListType(
        gqlTypePostParticipantPreview.nonNullable(),
      ).nonNullable(),
    ),
    field('isAuthor', graphQLBoolean.nonNullable()),
    // `beacon.status` smallint: 0 open, 6 closed by budding.
    field('status', graphQLInt.nonNullable()),
    field('expiresAt', graphQLString),
  ]);

// Budding a Request from a Post (plan C3, Arch §4.2).

/// `PostBudInviteOutcome` (plan §0). In `postBudInviteCandidates`,
/// `invited` means «can be invited now».
final gqlEnumPostBudInviteOutcome = enumTypeFromStrings(
  'PostBudInviteOutcome',
  const [
    'invited',
    'notEligible',
    'alreadyInvited',
    'recipientPaused',
    'blocked',
  ],
);

final gqlInputPostBudInvitee = GraphQLInputObjectType(
  'PostBudInviteeInput',
  inputFields: [
    GraphQLInputObjectField('userId', graphQLString.nonNullable()),
    GraphQLInputObjectField('note', graphQLString),
  ],
);

final gqlTypePostBudInviteeResult =
    GraphQLObjectType('PostBudInviteeResult', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('outcome', gqlEnumPostBudInviteOutcome.nonNullable()),
      ]);

/// `outcome`: `created` | `alreadyPromoted` (the stored bud result, also on
/// replay).
final gqlTypePostBudResult = GraphQLObjectType('PostBudResult', null)
  ..fields.addAll([
    field('outcome', graphQLString.nonNullable()),
    field('childBeaconId', graphQLString),
    field(
      'invitees',
      GraphQLListType(gqlTypePostBudInviteeResult.nonNullable()).nonNullable(),
    ),
  ]);

final gqlTypePostBudInviteCandidate =
    GraphQLObjectType('PostBudInviteCandidate', null)
      ..fields.addAll([
        field('userId', graphQLString.nonNullable()),
        field('warm', graphQLBoolean.nonNullable()),
        field('outcome', gqlEnumPostBudInviteOutcome.nonNullable()),
        field('pretick', graphQLBoolean.nonNullable()),
        field('viaUserId', graphQLString),
        field('hasWritten', graphQLBoolean.nonNullable()),
      ]);

// Author-invite lifecycle (plan C4, Arch §5).

/// `beacon_author_invite.status` by name.
final gqlEnumAuthorInviteStatus = enumTypeFromStrings(
  'AuthorInviteStatus',
  const [
    'pending',
    'accepted',
    'declined',
    'withdrawn',
    'expired',
    'superseded',
  ],
);

/// `beaconAuthorInviteCreate`: the outcome (plan §0 enum) and, when
/// `invited`, the new invite id.
final gqlTypeAuthorInviteCreateResult =
    GraphQLObjectType('AuthorInviteCreateResult', null)
      ..fields.addAll([
        field('outcome', gqlEnumPostBudInviteOutcome.nonNullable()),
        field('inviteId', graphQLString),
      ]);

/// Accept / decline / withdraw: the invite after the transition.
final gqlTypeAuthorInviteResult = GraphQLObjectType('AuthorInviteResult', null)
  ..fields.addAll([
    field('inviteId', graphQLString.nonNullable()),
    field('beaconId', graphQLString.nonNullable()),
    field('status', gqlEnumAuthorInviteStatus.nonNullable()),
  ]);

/// `myPendingAuthorInvites` (plan C6): a pending invite as its invitee sees
/// it — the Request summary, the inviter and the note.
final gqlTypePendingAuthorInvite =
    GraphQLObjectType('PendingAuthorInvite', null)
      ..fields.addAll([
        field('inviteId', graphQLString.nonNullable()),
        field('beaconId', graphQLString.nonNullable()),
        field('beaconTitle', graphQLString.nonNullable()),
        field('inviterId', graphQLString.nonNullable()),
        field('sourcePostId', graphQLString),
        field('note', graphQLString),
        field('createdAt', graphQLString.nonNullable()),
      ]);

/// `beaconAuthorInvites` (plan C6): one invite on the author's Request.
final gqlTypeBeaconAuthorInvite = GraphQLObjectType('BeaconAuthorInvite', null)
  ..fields.addAll([
    field('inviteId', graphQLString.nonNullable()),
    field('inviteeId', graphQLString.nonNullable()),
    field('status', gqlEnumAuthorInviteStatus.nonNullable()),
    field('note', graphQLString),
    field('createdAt', graphQLString.nonNullable()),
  ]);

/// An owner's private people tag (#699).
final gqlTypePersonTag = GraphQLObjectType('PersonTag', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('name', graphQLString.nonNullable()),
    field('glyph', graphQLString.nonNullable()),
    field('color', graphQLInt.nonNullable()),
    field('ord', graphQLInt.nonNullable()),
    field('count', graphQLInt.nonNullable()),
    field('countOffField', graphQLInt.nonNullable()),
  ]);

final gqlTypePersonTagSnapshotMember =
    GraphQLObjectType('PersonTagSnapshotMember', null)
      ..fields.addAll([
        field('kind', graphQLString.nonNullable()),
        field('id', graphQLString.nonNullable()),
        field('membershipId', graphQLString.nonNullable()),
        field('source', graphQLInt.nonNullable()),
      ]);

final gqlTypePersonTagSnapshot = GraphQLObjectType('PersonTagSnapshot', null)
  ..fields.addAll([
    field('tag', gqlTypePersonTag.nonNullable()),
    field(
      'members',
      GraphQLListType(gqlTypePersonTagSnapshotMember.nonNullable()),
    ),
  ]);

final gqlInputPersonTag = GraphQLInputObjectType(
  'PersonTagInput',
  inputFields: [
    GraphQLInputObjectField('id', graphQLString.nonNullable()),
    GraphQLInputObjectField('name', graphQLString.nonNullable()),
    GraphQLInputObjectField('glyph', graphQLString.nonNullable()),
    GraphQLInputObjectField('color', graphQLInt.nonNullable()),
    GraphQLInputObjectField('ord', graphQLInt.nonNullable()),
  ],
);

final gqlInputPersonTagSnapshotMember = GraphQLInputObjectType(
  'PersonTagSnapshotMemberInput',
  inputFields: [
    GraphQLInputObjectField('kind', graphQLString.nonNullable()),
    GraphQLInputObjectField('id', graphQLString.nonNullable()),
    GraphQLInputObjectField('membershipId', graphQLString.nonNullable()),
    GraphQLInputObjectField('source', graphQLInt.nonNullable()),
  ],
);

final GraphQLInputObjectType gqlInputPersonTagSnapshot =
    _PersonTagSnapshotInput();

final class _PersonTagSnapshotInput extends GraphQLInputObjectType {
  _PersonTagSnapshotInput()
    : super(
        'PersonTagSnapshotInput',
        inputFields: [
          GraphQLInputObjectField('tag', gqlInputPersonTag.nonNullable()),
          GraphQLInputObjectField(
            'members',
            _DynamicListType(gqlInputPersonTagSnapshotMember),
          ),
        ],
      );

  @override
  ValidationResult<Map<String, dynamic>> validate(String key, Object? input) {
    if (input is Map && input['members'] is List) {
      final validation = super.validate(key, input);
      if (validation.successful) return validation;
    }
    throw PeopleTagsException(
      peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
    );
  }
}

/// One `add`, `remove` or `keep` in `personTagMembersApply`.
/// `keep` converts an inherited membership to a manual one.
final gqlInputPersonTagMemberOp = GraphQLInputObjectType(
  'PersonTagMemberOpInput',
  inputFields: [
    GraphQLInputObjectField('tagId', graphQLString.nonNullable()),
    GraphQLInputObjectField('personId', graphQLString.nonNullable()),
    GraphQLInputObjectField('op', graphQLString.nonNullable()),
    GraphQLInputObjectField('source', graphQLInt.nonNullable()),
  ],
);

/// The people in one own tag (blocked people left out).
final gqlTypePersonTagMembers = GraphQLObjectType('PersonTagMembers', null)
  ..fields.addAll([
    field('tagId', graphQLString.nonNullable()),
    field(
      'personIds',
      GraphQLListType(graphQLString.nonNullable()).nonNullable(),
    ),
    field(
      'members',
      GraphQLListType(gqlTypePersonTagMember.nonNullable()).nonNullable(),
    ),
    field(
      'inherited',
      GraphQLListType(gqlTypePersonTagInherited.nonNullable()).nonNullable(),
    ),
  ]);

/// A tag member and the source of the membership.
final gqlTypePersonTagMember = GraphQLObjectType('PersonTagMember', null)
  ..fields.addAll([
    field('personId', graphQLString.nonNullable()),
    field('source', graphQLInt.nonNullable()),
  ]);

/// A tag member put there automatically, with their direct inviter.
final gqlTypePersonTagInherited = GraphQLObjectType('PersonTagInherited', null)
  ..fields.addAll([
    field('personId', graphQLString.nonNullable()),
    field('inviterId', graphQLString),
  ]);

/// The owner's tags a person is in: own tag ids and automatic tags.
final gqlTypePersonTagsOf = GraphQLObjectType('PersonTagsOf', null)
  ..fields.addAll([
    field(
      'own',
      GraphQLListType(graphQLString.nonNullable()).nonNullable(),
    ),
    field(
      'auto',
      GraphQLListType(gqlTypePersonAutoTagOf.nonNullable()).nonNullable(),
    ),
  ]);

/// An automatic tag list entry: how many people, and the filter switch.
final gqlTypePersonAutoTag = GraphQLObjectType('PersonAutoTag', null)
  ..fields.addAll([
    field('kind', graphQLInt.nonNullable()),
    field('count', graphQLInt.nonNullable()),
    field('showInFilters', graphQLBoolean.nonNullable()),
  ]);

/// An automatic tag one person carries; `direction` is set for invited only.
final gqlTypePersonAutoTagOf = GraphQLObjectType('PersonAutoTagOf', null)
  ..fields.addAll([
    field('kind', graphQLInt.nonNullable()),
    field('n', graphQLInt.nonNullable()),
    field('direction', graphQLInt.nonNullable()),
  ]);

/// Whether the "Tag them?" prompt may be shown, and why not.
final gqlTypePersonTagSuggestionState =
    GraphQLObjectType('PersonTagSuggestionState', null)
      ..fields.addAll([
        field('canSuggest', graphQLBoolean.nonNullable()),
        field('silencedUntil', graphQLDate),
        field('disabled', graphQLBoolean.nonNullable()),
      ]);

/// `[T!]!` typed over `dynamic`, so a decoded `List<dynamic>` passes
/// validation on executors that do not re-type variable lists.
final class _DynamicListType extends GraphQLListType<dynamic, dynamic> {
  _DynamicListType(GraphQLType<dynamic, dynamic> element)
    : super(element.nonNullable());

  @override
  GraphQLType<List<dynamic>, List<dynamic>> coerceToInputObject() => this;
}

/// Sort keys for one person on the People tab (see `peopleListMeta`).
final gqlTypePersonListMeta = GraphQLObjectType('PersonListMeta', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('newSince', graphQLDate),
    field('newReason', graphQLString),
    field('lastInteractionAt', graphQLDate),
  ]);

/// Half-open UTF-16 offsets into the quoted text.
final gqlTypeFieldSearchHighlight =
    GraphQLObjectType('FieldSearchHighlight', null)
      ..fields.addAll([
        field('start', graphQLInt.nonNullable()),
        field('end', graphQLInt.nonNullable()),
        field('kind', graphQLString.nonNullable()),
      ]);

final gqlTypeFieldSearchQuote = GraphQLObjectType('FieldSearchQuote', null)
  ..fields.addAll([
    field('source', graphQLString),
    field('statementId', graphQLString.nonNullable()),
    field('revisionId', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('text', graphQLString.nonNullable()),
    field(
      'highlights',
      GraphQLListType(gqlTypeFieldSearchHighlight.nonNullable()).nonNullable(),
    ),
  ]);

final gqlTypeFieldSearchPerson = GraphQLObjectType('FieldSearchPerson', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('displayName', graphQLString),
    field('handle', graphQLString),
    field('reason', graphQLString.nonNullable()),
    field('quote', gqlTypeFieldSearchQuote),
  ]);

final gqlTypeFieldSearchRequest = GraphQLObjectType('FieldSearchRequest', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('title', graphQLString.nonNullable()),
    field('status', graphQLInt.nonNullable()),
    field('hidden', graphQLBoolean.nonNullable()),
    field('lastActivityAt', graphQLString.nonNullable()),
    field('reason', graphQLString.nonNullable()),
  ]);

final gqlTypeFieldSearchPost = GraphQLObjectType('FieldSearchPost', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('rootExcerpt', graphQLString.nonNullable()),
    field('status', graphQLInt.nonNullable()),
    field('hidden', graphQLBoolean.nonNullable()),
    field('lastActivityAt', graphQLString.nonNullable()),
    field('expiresAt', graphQLString),
    field('reason', graphQLString.nonNullable()),
  ]);

final gqlTypeFieldSearchResult = GraphQLObjectType('FieldSearchResult', null)
  ..fields.addAll([
    field('people', GraphQLListType(gqlTypeFieldSearchPerson.nonNullable())),
    field('requests', GraphQLListType(gqlTypeFieldSearchRequest.nonNullable())),
    field('posts', GraphQLListType(gqlTypeFieldSearchPost.nonNullable())),
    field('availability', graphQLString.nonNullable()),
    field('emptyReason', graphQLString),
    field('nextCursor', graphQLString),
  ]);

final gqlTypeForwardSuggestions = GraphQLObjectType('ForwardSuggestions', null)
  ..fields.addAll([
    field('query', graphQLString.nonNullable()),
    field(
      'people',
      GraphQLListType(gqlTypeFieldSearchPerson.nonNullable()).nonNullable(),
    ),
    field('availability', graphQLString.nonNullable()),
  ]);

final gqlTypePersonFieldItem = GraphQLObjectType('PersonFieldItem', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('kind', graphQLInt.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('title', graphQLString.nonNullable()),
    field('rootExcerpt', graphQLString.nonNullable()),
    field('status', graphQLInt.nonNullable()),
    field('hidden', graphQLBoolean.nonNullable()),
    field('canHide', graphQLBoolean.nonNullable()),
    field('lastActivityAt', graphQLString.nonNullable()),
    field('expiresAt', graphQLString),
  ]);

final gqlTypePersonFieldCounts = GraphQLObjectType('PersonFieldCounts', null)
  ..fields.addAll([
    field('active', graphQLInt.nonNullable()),
    field('closed', graphQLInt.nonNullable()),
    field('hidden', graphQLInt.nonNullable()),
  ]);

final gqlTypePersonFieldItemsPage =
    GraphQLObjectType('PersonFieldItemsPage', null)
      ..fields.addAll([
        field('items', GraphQLListType(gqlTypePersonFieldItem.nonNullable())),
        field('nextCursor', graphQLString),
        field('counts', gqlTypePersonFieldCounts.nonNullable()),
      ]);
