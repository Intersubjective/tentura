import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart' show kPhantomsEnabled;
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/coordination_responsibility.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/pending_help_offer.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/features/forward/domain/entity/placeholder_forward.dart';
import 'package:tentura/features/forward/domain/forward_trail.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';

part 'beacon_view_state.freezed.dart';

sealed class TimelineEntry implements Comparable<TimelineEntry> {
  DateTime get timestamp;

  @override
  int compareTo(TimelineEntry other) => other.timestamp.compareTo(timestamp);
}

/// Help offerer joined (one row in helpOffers tab; not itself a timeline variant).
class TimelineHelpOffer {
  TimelineHelpOffer({
    required this.user,
    required this.message,
    required this.createdAt,
    required this.updatedAt,
    this.isWithdrawn = false,
    this.helpType,
    this.roleLabel,
    this.coordinationResponse,
    this.coordinationResponseAt,
    this.coordinationResponseAuthorId,
    this.withdrawReason,
    this.roomAccess,
    this.admissionAction,
    this.lastDeclineReason,
    this.lastRemoveReason,
    this.stakeState = CommitmentStakeState.none,
    this.offerKind = 0,
    this.isDirectAuthorForward = false,
    this.authorSeenAt,
    this.backupDecisionPending,
    this.editedAt,
  });
  final Profile user;
  final String message;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isWithdrawn;
  final String? helpType;
  final String? roleLabel;
  final CoordinationResponseType? coordinationResponse;

  /// When the author last set [coordinationResponse] (accepting the offer
  /// is one); unlike [updatedAt], an edit of the offer leaves it.
  final DateTime? coordinationResponseAt;

  /// Who last set [coordinationResponse]: on an accept, the one who accepted
  /// (the author or a steward).
  final String? coordinationResponseAuthorId;
  final String? withdrawReason;

  /// `beacon_participants.room_access` for this helpOfferer when known.
  final int? roomAccess;
  final HelpOfferAdmissionAction? admissionAction;
  final String? lastDeclineReason;
  final String? lastRemoveReason;
  final CommitmentStakeState stakeState;
  final int offerKind;
  final bool isDirectAuthorForward;
  final DateTime? authorSeenAt;
  final bool? backupDecisionPending;

  /// When the helper last edited the offer's text or help types; null when
  /// never. Unlike [updatedAt], accepting or admitting the offer leaves it.
  final DateTime? editedAt;

  bool get isEdited => !isWithdrawn && editedAt != null;

  /// [offerKind] of an ordinary offer.
  static const offerKindRegular = 0;

  /// [offerKind] of a backup offer: made by someone who could step in if the
  /// accepted helpers fall through.
  static const offerKindBackup = helpOfferBackupKind;

  bool get isBackup => offerKind == offerKindBackup;

  /// A declined offer can also be marked withdrawn on the wire.
  HelpOfferEndKind get endKind => helpOfferEndKind(
    isWithdrawn: isWithdrawn,
    admissionAction: admissionAction,
    stakeState: stakeState,
    withdrawReason: withdrawReason,
    coordinationResponse: coordinationResponse,
  );

  TimelineHelpOffer copyWith({
    Profile? user,
    String? message,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isWithdrawn,
    String? helpType,
    String? roleLabel,
    CoordinationResponseType? coordinationResponse,
    DateTime? coordinationResponseAt,
    String? coordinationResponseAuthorId,
    String? withdrawReason,
    int? roomAccess,
    HelpOfferAdmissionAction? admissionAction,
    String? lastDeclineReason,
    String? lastRemoveReason,
    CommitmentStakeState? stakeState,
    int? offerKind,
    bool? isDirectAuthorForward,
    DateTime? authorSeenAt,
    DateTime? editedAt,
  }) => TimelineHelpOffer(
    user: user ?? this.user,
    message: message ?? this.message,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isWithdrawn: isWithdrawn ?? this.isWithdrawn,
    helpType: helpType ?? this.helpType,
    roleLabel: roleLabel ?? this.roleLabel,
    coordinationResponse: coordinationResponse ?? this.coordinationResponse,
    coordinationResponseAt:
        coordinationResponseAt ?? this.coordinationResponseAt,
    coordinationResponseAuthorId:
        coordinationResponseAuthorId ?? this.coordinationResponseAuthorId,
    withdrawReason: withdrawReason ?? this.withdrawReason,
    roomAccess: roomAccess ?? this.roomAccess,
    admissionAction: admissionAction ?? this.admissionAction,
    lastDeclineReason: lastDeclineReason ?? this.lastDeclineReason,
    lastRemoveReason: lastRemoveReason ?? this.lastRemoveReason,
    stakeState: stakeState ?? this.stakeState,
    offerKind: offerKind ?? this.offerKind,
    isDirectAuthorForward: isDirectAuthorForward ?? this.isDirectAuthorForward,
    authorSeenAt: authorSeenAt ?? this.authorSeenAt,
    backupDecisionPending: backupDecisionPending,
    editedAt: editedAt ?? this.editedAt,
  );
}

/// Help offerer offered help at [createdAt].
class TimelineHelpOfferCreated extends TimelineEntry {
  TimelineHelpOfferCreated({
    required this.helpOfferer,
    required this.message,
    required this.createdAt,
    this.helpType,
  });
  final Profile helpOfferer;
  final String message;
  final String? helpType;
  final DateTime createdAt;

  @override
  DateTime get timestamp => createdAt;
}

/// Help offer message/help type changed ([updatedAt]).
class TimelineHelpOfferUpdated extends TimelineEntry {
  TimelineHelpOfferUpdated({
    required this.helpOfferer,
    required this.message,
    required this.updatedAt,
    this.helpType,
  });
  final Profile helpOfferer;
  final String message;
  final String? helpType;
  final DateTime updatedAt;

  @override
  DateTime get timestamp => updatedAt;
}

/// Beacon author set/changed coordination response for [helpOfferer]'s help offer.
class TimelineAuthorCoordinationResponse extends TimelineEntry {
  TimelineAuthorCoordinationResponse({
    required this.author,
    required this.helpOfferer,
    required this.response,
    required this.at,
  });
  final Profile author;
  final Profile helpOfferer;
  final CoordinationResponseType response;
  final DateTime at;

  @override
  DateTime get timestamp => at;
}

/// Help offerer withdrew at [withdrawnAt].
class TimelineHelpOfferWithdrawn extends TimelineEntry {
  TimelineHelpOfferWithdrawn({
    required this.helpOfferer,
    required this.message,
    required this.withdrawnAt,
    this.withdrawReason,
  });
  final Profile helpOfferer;
  final String message;
  final String? withdrawReason;
  final DateTime withdrawnAt;

  @override
  DateTime get timestamp => withdrawnAt;
}

/// Beacon-level coordination status changed (computed or set by author).
class TimelineBeaconCoordinationStatusChanged extends TimelineEntry {
  TimelineBeaconCoordinationStatusChanged({
    required this.author,
    required this.status,
    required this.at,
  });

  final Profile author;
  final BeaconStatus status;
  final DateTime at;

  @override
  DateTime get timestamp => at;
}

class TimelineCreation extends TimelineEntry {
  TimelineCreation({required this.author, required this.createdAt});
  final Profile author;
  final DateTime createdAt;

  @override
  DateTime get timestamp => createdAt;
}

/// [BeaconViewState.viewerTrail] per state instance: a state is immutable, so
/// its trail never changes.
final _viewerTrailMemo = Expando<List<ForwardEdge>>('viewerTrail');

/// A failed first read can be retried; a failed refresh can still serve data.
enum ForwardsLoad { idle, loading, loaded, failed, lastGood }

enum BeaconContextLoad { loading, failed, loaded }

enum HelpOfferReviewAction { accept, decline, keepStandby }

enum BeaconContextPhase { unresolved, loaded, failed, lastGood }

/// The authority of a context projection, independently of its payload.
/// In particular a failed read cannot manufacture a successful empty value.
sealed class BeaconContextSlice {
  const BeaconContextSlice();

  static const BeaconContextSlice unresolved = _ContextPending();
  static const BeaconContextSlice loaded = _ContextLoaded(isEmpty: false);
  static const BeaconContextSlice loadedEmpty = _ContextLoaded(isEmpty: true);

  bool get hasValue => switch (this) {
    _ContextLoaded() => true,
    _ContextFailure(:final keptValue) => keptValue,
    _ContextPending() => false,
  };

  BeaconContextPhase get phase => switch (this) {
    _ContextPending() => BeaconContextPhase.unresolved,
    _ContextLoaded() => BeaconContextPhase.loaded,
    _ContextFailure(:final keptValue) =>
      keptValue ? BeaconContextPhase.lastGood : BeaconContextPhase.failed,
  };

  bool get isLoadedEmpty => switch (this) {
    _ContextLoaded(:final isEmpty) => isEmpty,
    _ => false,
  };

  Object? get error => switch (this) {
    _ContextFailure(:final cause) => cause,
    _ => null,
  };

  BeaconContextSlice failedWith(Object cause) =>
      _ContextFailure(cause, keptValue: hasValue);
}

final class _ContextPending extends BeaconContextSlice {
  const _ContextPending();
}

final class _ContextLoaded extends BeaconContextSlice {
  const _ContextLoaded({required this.isEmpty});
  final bool isEmpty;
}

final class _ContextFailure extends BeaconContextSlice {
  const _ContextFailure(this.cause, {required this.keptValue});

  final Object cause;
  final bool keptValue;
}

/// The Request page's own load phase. One value, so the page cannot be
/// "unavailable" and "read" at once, or failed after it was read.
@immutable
sealed class BeaconViewLoad {
  const BeaconViewLoad();

  /// Not read yet, or reading again after the Request was unavailable.
  static const loading = BeaconViewLoading();

  /// The Request is read; its context (offers, room) is still coming.
  static const contentRead = BeaconViewContentRead();

  /// The Request and its context are read.
  static const ready = BeaconViewReady();

  /// The server returned no readable Request.
  static const unavailable = BeaconViewUnavailable();
}

final class BeaconViewLoading extends BeaconViewLoad {
  const BeaconViewLoading();
}

final class BeaconViewContentRead extends BeaconViewLoad {
  const BeaconViewContentRead();
}

final class BeaconViewReady extends BeaconViewLoad {
  const BeaconViewReady();
}

final class BeaconViewUnavailable extends BeaconViewLoad {
  const BeaconViewUnavailable({this.authorName});

  final String? authorName;

  @override
  bool operator ==(Object other) =>
      other is BeaconViewUnavailable && other.authorName == authorName;

  @override
  int get hashCode => authorName.hashCode;
}

/// The first read failed before the Request arrived.
final class BeaconViewLoadFailed extends BeaconViewLoad {
  const BeaconViewLoadFailed(this.error);

  final Object error;

  @override
  bool operator ==(Object other) =>
      other is BeaconViewLoadFailed && other.error == error;

  @override
  int get hashCode => error.hashCode;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class BeaconViewState extends StateBase with _$BeaconViewState {
  const factory BeaconViewState({
    required Beacon beacon,
    @Default([]) List<TimelineEntry> timeline,
    @Default([]) List<TimelineHelpOffer> helpOffers,
    Set<String>? pendingBackupOfferers,
    @Default(false) bool backupOfferAttentionFailed,
    String? offerDecisionInFlight,
    @Default(false) bool isHelpOffered,
    @Default(Profile()) Profile myProfile,

    /// Current user's inbox stance for this beacon (`null` = no inbox row).
    InboxItemStatus? inboxStatus,

    /// First-follow disclosure for this view, not a projection of Inbox state.
    @Default(false) bool showFollowDisclosure,

    /// Forward trail + notes (same payload as inbox cards) when the user has an inbox row.
    @Default(InboxProvenance.empty) InboxProvenance forwardProvenance,
    @Default('') String inboxLatestNotePreview,

    /// Forward edges where the current user is the sender for this beacon.
    @Default([]) List<ForwardEdge> myForwards,

    /// Forward edges involving the viewer (sender or recipient), newest first  -  Forwards screen feed.
    @Default([]) List<ForwardEdge> viewerForwardEdges,

    /// V2 metadata, loaded independently of the base trail in People.
    @Default({}) Map<String, ForwardGraphEdge> forwardPreapprovals,
    @Default([]) List<PlaceholderForward> pendingPlaceholderForwards,

    /// Capability tags per forward edge, keyed by `'${senderId}__${recipientId}'`.
    @Default({}) Map<String, List<String>> forwardReasonSlugs,

    /// V2 `beaconInvolvement` id sets (for recipient reaction icons on [myForwards]).
    @Default({}) Set<String> involvementHelpOfferedIds,
    @Default({}) Set<String> involvementWatchingIds,
    @Default({}) Set<String> involvementOnwardForwarderIds,
    @Default({}) Set<String> involvementRejectedIds,

    /// True when the current user has forwarded this beacon at least once.
    @Default(false) bool hasForwardedThisBeaconOnce,

    @Default(ForwardsLoad.idle) ForwardsLoad forwardsLoad,
    Object? forwardsLoadError,

    @Default(BeaconContextSlice.unresolved) BeaconContextSlice membershipRead,
    @Default(BeaconContextSlice.unresolved) BeaconContextSlice ownOfferRead,
    @Default(BeaconContextSlice.unresolved) BeaconContextSlice offersRead,
    @Default(BeaconContextSlice.unresolved) BeaconContextSlice closureRead,

    @Default([]) List<BeaconFactCard> factCards,
    DateTime? pinnedFactsSeenAt,

    /// From V2 room APIs when the viewer has room access (else empty / null).
    @Default([]) List<BeaconParticipant> roomParticipants,

    /// True after [roomParticipants] has been populated at least once this load.
    @Default(false) bool roomParticipantsLoaded,

    /// Full admitted-helper roster from Hasura (author excluded).
    @Default([]) List<Profile> admittedHelperRoster,

    /// True after [admittedHelperRoster] has been fetched this load.
    @Default(false) bool admittedHelpersLoaded,

    /// Admitted helpers the viewer trusts or worked a past Request with;
    /// fetched only for the showcase (viewer not let in).
    @Default({}) Set<String> teamAcquaintanceIds,

    BeaconRoomState? beaconRoomCue,
    CoordinationItem? openCoordinationBlocker,

    /// Members who have seen the latest next step / status update, as
    /// far as the server tells this viewer (empty for everyone else).
    @Default([]) List<RoomReadWatermark> latestUpdateReaders,

    /// Server-backed coordination events (Phase 5+); empty when no room API access.
    @Default([]) List<BeaconActivityEvent> roomActivityEvents,

    /// Explicit YOU-line responsibility counts for the current viewer.
    CoordinationResponsibility? youResponsibility,

    /// Closure snapshot when lifecycle is wrapping up (author status sheet).
    ClosureState? closureState,

    /// Server-derived display projection for author gate fields.
    BeaconDisplayStatusDto? displayStatus,

    @Default(StateIsSuccess()) StateStatus status,

    /// Beacon, display status and offers have arrived once. Refreshes and
    /// secondary room enrichment never reset this first-load latch.
    @Default(false) bool firstLoadDone,

    /// Where the Request's own read stands.
    @Default(BeaconViewLoad.loading) BeaconViewLoad load,
  }) = _BeaconViewState;

  const BeaconViewState._();

  bool get forwardsLoaded =>
      forwardsLoad == ForwardsLoad.loaded ||
      forwardsLoad == ForwardsLoad.lastGood;

  bool get forwardsLoadedEmpty =>
      forwardsLoad == ForwardsLoad.loaded && myForwards.isEmpty;

  BeaconContextPhase get membershipLoad => membershipRead.phase;
  BeaconContextPhase get ownOfferLoad => ownOfferRead.phase;
  BeaconContextPhase get offersLoad => offersRead.phase;
  BeaconContextPhase get closureLoad => closureRead.phase;

  bool get needsFinalCheckRetry =>
      beacon.status == BeaconStatus.reviewOpen &&
      (closureLoad == BeaconContextPhase.failed ||
          closureLoad == BeaconContextPhase.lastGood);
  Object? get offersLoadError => offersRead.error;

  bool get membershipLoadedEmpty => membershipRead.isLoadedEmpty;
  bool get ownOfferLoadedEmpty => ownOfferRead.isLoadedEmpty;
  bool get offersLoadedEmpty => offersRead.isLoadedEmpty;

  /// The bool used by legacy presentation code is not an authoritative no
  /// until the viewer's own offer was read (or they made the offer locally).
  bool? get authoritativeHelpOffered =>
      ownOfferRead.hasValue ? isHelpOffered : null;

  BeaconContextLoad get contextLoad {
    if (load is! BeaconViewReady) return BeaconContextLoad.loading;
    if (_requiredContextError != null) {
      return BeaconContextLoad.failed;
    }
    return BeaconContextLoad.loaded;
  }

  bool get canOfferHelp =>
      contextLoad == BeaconContextLoad.loaded &&
      !isBeaconMine &&
      !isHelpOffered &&
      // A Post addressee keeps Discussion access without becoming a helper.
      !roomParticipants.any(
        (p) =>
            p.userId == myProfile.id &&
            p.roomAccess == RoomAccessBits.admitted &&
            p.role != BeaconParticipantRoleBits.addressee,
      ) &&
      beacon.allowsNewHelpOfferAsNonAuthor;

  /// Keep the failed Discussion offscreen until its retry has a verdict.
  bool get retryingContext =>
      load is BeaconViewContentRead && _requiredContextError != null;

  Object? get contextLoadError =>
      contextLoad == BeaconContextLoad.failed ? _requiredContextError : null;

  Object? get _requiredContextError =>
      membershipLoad == BeaconContextPhase.failed
      ? membershipRead.error
      : ownOfferLoad == BeaconContextPhase.failed
      ? ownOfferRead.error
      : null;

  bool get forwardsLoading => forwardsLoad == ForwardsLoad.loading;

  /// True once the Request itself has been read (title, status, etc.).
  bool get beaconContentLoaded =>
      load is BeaconViewContentRead || load is BeaconViewReady;

  /// True once the Request's context has been read too (help offers, room
  /// participants, room state, fact cards, inbox context).
  bool get beaconContextLoaded => contextLoad == BeaconContextLoad.loaded;

  /// Server returned no readable beacon (gated `beacon_by_pk` null).
  bool get beaconUnavailable => load is BeaconViewUnavailable;

  /// Why the first read failed; null in every other phase.
  Object? get loadError => switch (load) {
    BeaconViewLoadFailed(:final error) => error,
    _ => null,
  };

  bool get hasError => loadError != null;

  bool get isBeaconMine => beacon.author.id == myProfile.id;

  /// The viewer has a help-offer row on this Request, including one they
  /// withdrew or the author removed. [isHelpOffered] is only a live offer
  /// (status 0), so a helper who left before close would miss the result
  /// the server already has for them. Someone who never offered has
  /// no row.
  bool get viewerOfferedHelp =>
      isHelpOffered || helpOffers.any((offer) => offer.user.id == myProfile.id);

  /// The author's own live Request that is discoverable in the Field: the
  /// case where "sent to nobody yet" is worth saying.
  bool get _isAuthorsLiveFieldRequest =>
      isBeaconMine &&
      beacon.isRequest &&
      beacon.isDiscoverable &&
      beacon.status == BeaconStatus.open;

  /// Overview can load closed history with the other Request reads.
  bool get needsOverviewForwardStatus =>
      forwardsLoad == ForwardsLoad.idle &&
      (_isAuthorsLiveFieldRequest ||
          kPhantomsEnabled &&
              isBeaconMine &&
              beacon.isRequest &&
              beacon.status.allowsForward ||
          beacon.status == BeaconStatus.closed &&
              ((isBeaconMine && beacon.isRequest) ||
                  canReadMemberForwards(beacon)));

  /// Admitted members can have placeholder sends without a help-offer cue.
  bool get canPrefetchForwards =>
      beaconContextLoaded && canReadMemberForwards(beacon);

  bool get canPrefetchPeopleForwards =>
      beaconContextLoaded &&
      forwardsLoad == ForwardsLoad.idle &&
      (beacon.accessLevel?.isMember ?? true);

  static bool canReadMemberForwards(Beacon beacon) =>
      kPhantomsEnabled &&
      beacon.isRequest &&
      beacon.accessLevel == BeaconAccessLevel.member &&
      BeaconAccessReason.decode(
        beacon.accessReasons,
      ).contains(BeaconAccessReason.admitted);

  bool get canPrefetchOverviewForwards =>
      canPrefetchForwards &&
      (displayStatus?.hasPendingPlaceholderForwards ?? false);

  /// This viewer's forward trail ([viewerForwardTrail] of
  /// [viewerForwardEdges]), derived once per state and reused by every helper
  /// tile and the Forwards fold of one build.
  List<ForwardEdge> get viewerTrail =>
      _viewerTrailMemo[this] ??= List.unmodifiable(
        viewerForwardTrail(viewerForwardEdges, viewerUserId: myProfile.id),
      );

  bool get canReadForwardPreapprovals =>
      beacon.isRequest &&
      viewerTrail.any(
        (edge) => !edge.isCancelled && edge.sender.id == beacon.author.id,
      );

  List<ForwardEdge> get peopleForwardTrail => [
    for (final edge in viewerTrail)
      if (forwardPreapprovals[edge.id] case final approval?)
        edge.copyWith(
          preapprovedAt: approval.preapprovedAt,
          preapprovalConsumedAt: approval.preapprovalConsumedAt,
          preapprovalRevokedAt: approval.preapprovalRevokedAt,
          recipientPreapproved: approval.recipientPreapproved,
        )
      else
        edge,
  ];

  int get forwardRowCount =>
      viewerTrail.length + pendingPlaceholderForwards.length;

  /// An unresolved or failed first read is not a zero-recipient result.
  int? get overviewForwardCount => forwardsLoaded ? forwardRowCount : null;

  /// [offer] as its helper card tells it: the "forwarded directly" claim
  /// follows this viewer's forward trail, the same data People › Forwards
  /// shows, so the two never disagree.
  TimelineHelpOffer offerOnForwardTrail(TimelineHelpOffer offer) {
    final direct = directAuthorForwardOnViewerTrail(
      serverSaysDirect: offer.isDirectAuthorForward,
      trail: viewerTrail,
      viewerUserId: myProfile.id,
      authorId: beacon.author.id,
      helperId: offer.user.id,
    );
    return direct == offer.isDirectAuthorForward
        ? offer
        : offer.copyWith(isDirectAuthorForward: direct);
  }

  /// A helper card would claim a direct author forward that only this
  /// viewer's forward trail can confirm, and the trail is not read yet.
  bool get needsTrailForDirectForward =>
      forwardsLoad == ForwardsLoad.idle &&
      helpOffers.any(
        (o) =>
            o.isDirectAuthorForward &&
            (isBeaconMine || o.user.id == myProfile.id),
      );

  /// The viewer is "inside" the Request: its author or a member let in
  /// (steward, admitted helper, admitted Post addressee). Inside viewers get
  /// the operational HUD; everyone else gets the showcase.
  /// A null access level (local fixtures) keeps the HUD.
  bool get isInsideRequest =>
      isBeaconMine || (beacon.accessLevel?.isMember ?? true);
  bool get isBeaconNotMine => beacon.author.id != myProfile.id;

  /// Active help offer row for the current viewer, if any.
  TimelineHelpOffer? get myActiveHelpOffer {
    for (final c in helpOffers) {
      if (!c.isWithdrawn && c.user.id == myProfile.id) {
        return c;
      }
    }
    return null;
  }

  /// The viewer's offer the author declined, while they have no active one.
  /// Drives the "Your offer was declined" notice on Now.
  TimelineHelpOffer? get myDeclinedHelpOffer {
    if (isBeaconMine || myActiveHelpOffer != null) return null;
    for (final c in helpOffers) {
      if (c.user.id == myProfile.id &&
          c.isWithdrawn &&
          c.admissionAction == HelpOfferAdmissionAction.decline) {
        return c;
      }
    }
    return null;
  }

  /// Author signaled this help offer may use the beacon room (`notSuitable` counts as denial).
  ///
  /// Also true when the server auto-admitted the viewer (author direct forward):
  /// `roomAccess` is `RoomAccessBits.admitted` before any coordination row.
  bool get hasRoomAdmission {
    final c = myActiveHelpOffer;
    if (c == null) return false;
    final ra = c.roomAccess;
    if (ra != null && ra == RoomAccessBits.admitted) return true;
    final r = c.coordinationResponse;
    return r != null && r != CoordinationResponseType.notSuitable;
  }

  /// Non-author viewer has offered help but has not received an admitting coordination signal.
  bool get isRoomAdmissionBlocked =>
      !isBeaconMine && isHelpOffered && !hasRoomAdmission;

  /// True when the viewer has been promoted to Beacon Steward.
  bool get isSteward => roomParticipants.any(
    (p) =>
        p.userId == myProfile.id &&
        p.role == BeaconParticipantRoleBits.steward &&
        p.roomAccess == RoomAccessBits.admitted,
  );

  /// A former Post member (addressee) still in the chat who has not offered
  /// help: the intermediate state shown on the Request screen.
  bool get isPostOriginParticipant =>
      !isBeaconMine &&
      !isHelpOffered &&
      roomParticipants.any(
        (p) =>
            p.userId == myProfile.id &&
            p.role == BeaconParticipantRoleBits.addressee &&
            p.roomAccess == RoomAccessBits.admitted,
      );

  /// True for the beacon author or a promoted Steward.
  bool get isAuthorOrSteward => isBeaconMine || isSteward;

  /// Offers «Decline remaining offers» would decline, as far as this
  /// client can tell: live ordinary offers from people not admitted (an
  /// addressee may be). Backup offers and accepted helpers are left alone.
  /// The server re-checks under its locks and is the authority.
  List<TimelineHelpOffer> get remainingPendingOffers {
    final authorId = beacon.author.id;
    final admittedHelperIds = {for (final p in admittedHelperRoster) p.id};
    final participantById = {for (final p in roomParticipants) p.userId: p};
    return [
      for (final c in helpOffers)
        if (!c.isWithdrawn &&
            c.offerKind == 0 &&
            c.user.id != authorId &&
            c.stakeState != CommitmentStakeState.acknowledged &&
            !admittedHelperIds.contains(c.user.id) &&
            !_admittedOtherThanAddressee(participantById[c.user.id]))
          c,
    ];
  }

  static bool _admittedOtherThanAddressee(BeaconParticipant? p) =>
      p != null &&
      p.roomAccess == RoomAccessBits.admitted &&
      p.role != BeaconParticipantRoleBits.addressee;

  /// «Decline remaining offers» is offered: the author (or a steward) after
  /// «Enough help», with offers still waiting.
  bool get canDeclineRemainingOffers =>
      isAuthorOrSteward &&
      beacon.status == BeaconStatus.enoughHelp &&
      remainingPendingOffers.isNotEmpty;

  /// May create/edit coordination items and the room current line (author,
  /// steward, or admitted room member; mirrors server coordination access).
  bool get canCoordinateInBeaconRoom {
    if (!beacon.status.allowsCoordination) return false;
    if (isAuthorOrSteward) return true;
    if (isHelpOffered && hasRoomAdmission) return true;
    return roomParticipants.any(
      (p) =>
          p.userId == myProfile.id && p.roomAccess == RoomAccessBits.admitted,
    );
  }

  /// Room chip only when the viewer may use room APIs (mirrors server: author,
  /// steward, or admitted participant). Non-authors without a help offer or
  /// coordination admission must not navigate  -  they get [isRoomAdmissionBlocked]
  /// or no room chip.
  bool get canNavigateBeaconRoom =>
      isBeaconMine || isSteward || (isHelpOffered && hasRoomAdmission);

  bool get coordinationDeniesRoomAdmission =>
      myActiveHelpOffer?.coordinationResponse ==
      CoordinationResponseType.notSuitable;

  /// Active (non-withdrawn) help-offerers on the General face pile.
  List<Profile> get activeHelpOfferUsers => [
    for (final offer in helpOffers)
      if (!offer.isWithdrawn) offer.user,
  ];

  /// Room access-unavailable banner applies unless the viewer is waiting on
  /// the author after offering help (Items tab shows waiting copy instead).
  bool get showsRoomAccessUnavailableBanner =>
      !isRoomAdmissionBlocked || coordinationDeniesRoomAdmission;

  /// The Overview needs the roster as well as offers: a matching admitted
  /// participant can make an otherwise unanswered offer ineligible.
  BeaconContextPhase get offerReviewPhase {
    if (offersLoad == BeaconContextPhase.failed ||
        membershipLoad == BeaconContextPhase.failed) {
      return BeaconContextPhase.failed;
    }
    if (!offersRead.hasValue || !membershipRead.hasValue) {
      return BeaconContextPhase.unresolved;
    }
    if (offersLoad == BeaconContextPhase.lastGood ||
        membershipLoad == BeaconContextPhase.lastGood) {
      return BeaconContextPhase.lastGood;
    }
    return BeaconContextPhase.loaded;
  }

  bool get canReviewOffersOnOverview =>
      beacon.isRequest && isAuthorOrSteward && beacon.canReadInvolvement;

  HelpOfferReviewAction? primaryHelpOfferDecision(TimelineHelpOffer offer) =>
      _primaryHelpOfferDecision(
        offer,
        // Receipts are private to the author; a steward uses the roster alone.
        pendingBackup: isBeaconMine
            ? pendingBackupOfferers?.contains(offer.user.id) ?? false
            : isSteward &&
                  (beacon.status != BeaconStatus.enoughHelp ||
                      offer.backupDecisionPending == true),
      );

  /// A potentially eligible backup can still be displayed on Overview, but
  /// its decisions need a confirmed receipt, not just the roster row.
  bool isBackupOfferAwaitingReviewStatus(TimelineHelpOffer offer) =>
      backupOfferAttentionFailed &&
      offer.isBackup &&
      _primaryHelpOfferDecision(offer, pendingBackup: true) != null;

  HelpOfferReviewAction? _primaryHelpOfferDecision(
    TimelineHelpOffer offer, {
    required bool pendingBackup,
  }) {
    if (!canReviewOffersOnOverview ||
        !offersRead.hasValue ||
        !membershipRead.hasValue ||
        offer.user.id == beacon.author.id ||
        offer.user.id == myProfile.id ||
        offer.stakeState == CommitmentStakeState.acknowledged) {
      return null;
    }
    final decision = (
      backup: offer.isBackup,
      withdrawn: offer.isWithdrawn,
      answered: offer.coordinationResponse != null,
      admitted:
          offer.roomAccess == RoomAccessBits.admitted ||
          roomParticipants.any(
            (p) =>
                p.userId == offer.user.id &&
                p.roomAccess == RoomAccessBits.admitted,
          ),
    );
    if (isActionablePendingOffer(
      status: beacon.status,
      viewerCanAct: isAuthorOrSteward,
      offer: decision,
      hasPendingBackupDecision: pendingBackup,
    )) {
      return HelpOfferReviewAction.accept;
    }
    return beacon.status == BeaconStatus.enoughHelp &&
            decision.backup &&
            pendingBackup &&
            !decision.withdrawn &&
            !decision.answered &&
            !decision.admitted
        ? HelpOfferReviewAction.keepStandby
        : null;
  }

  /// Pending author triage only — excludes withdrawn offers, helpers already
  /// coordinated, and helpers already in the room (`roomAccess == admitted`
  /// on the offer row or matching participant; auto-admit / direct forward).
  int get pendingBackupOfferCount => isBeaconMine
      ? {
          for (final offer in helpOffers)
            if (offer.isBackup &&
                primaryHelpOfferDecision(offer) == HelpOfferReviewAction.accept)
              offer.user.id,
        }.length
      : 0;

  bool get hasUnansweredOrdinaryOffers =>
      _unansweredOffers(ordinaryOnly: true).isNotEmpty;

  int get unansweredHelpOffersCount => _unansweredOffers().length;

  Set<String> _unansweredOffers({bool ordinaryOnly = false}) {
    final admittedUserIds = {
      for (final p in roomParticipants)
        if (p.roomAccess == RoomAccessBits.admitted) p.userId,
    };
    return {
      for (final offer in helpOffers)
        if ((!ordinaryOnly || !offer.isBackup) &&
            isActionablePendingOffer(
              status: beacon.status,
              viewerCanAct: isBeaconMine,
              offer: (
                backup: offer.isBackup,
                withdrawn: offer.isWithdrawn,
                answered: offer.coordinationResponse != null,
                admitted:
                    offer.roomAccess == RoomAccessBits.admitted ||
                    admittedUserIds.contains(offer.user.id),
              ),
              hasPendingBackupDecision:
                  pendingBackupOfferers?.contains(offer.user.id) ?? false,
            ))
          offer.user.id,
    };
  }

  int get needCoordinationHelpOffersCount => helpOffers
      .where(
        (c) =>
            !c.isWithdrawn &&
            c.coordinationResponse == CoordinationResponseType.needCoordination,
      )
      .length;
}
