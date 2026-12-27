import 'dart:async';

import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart' show kPhantomsEnabled;
import 'package:tentura/features/beacon_threads/domain/room_host.dart';

import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_people_optimistic.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_status.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/features/forward/domain/entity/placeholder_forward.dart';
import 'package:tentura/features/forward/domain/forward_trail.dart';
import 'package:tentura/ui/bloc/reload_when_online.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/features/beacon/ui/util/beacon_delete_ui.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/message/inbox_messages.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';

import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';

import '../../data/repository/follow_disclosure_preferences.dart';
import '../../domain/help_offer_row_record.dart';
import '../../domain/help_offer_submission.dart';
import '../../domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/beacon/domain/exception.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/server_error_copy.dart';
import 'package:tentura/features/beacon_threads/domain/exception/beacon_fact_already_pinned_exception.dart';
import 'package:tentura/features/beacon_threads/domain/exception/beacon_fact_pin_after_message_exception.dart';
import 'package:tentura/features/beacon_threads/ui/message/discussion_read_only_message.dart';
import 'package:tentura/features/beacon_threads/ui/message/beacon_room_fact_messages.dart';
import '../message/beacon_status_messages.dart';
import '../message/help_offer_messages.dart';
import 'beacon_view_state.dart';
import 'timeline_help_offer_mapping.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'beacon_view_state.dart';

/// One slice of a Request read: its `value`, or `kept` when a background
/// refresh of it failed and the screen keeps the value it already shows.
typedef _Slice<T> = ({T? value, bool kept});

/// Capture a context read at the I/O boundary. A successful nullable result
/// (no own offer, no closure) is different from a failed read.
sealed class _ContextResult<T> {
  const _ContextResult();

  static Future<_ContextResult<T>> capture<T>(Future<T> request) =>
      request.then<_ContextResult<T>>(
        _ContextValue<T>.new,
        onError: _ContextError<T>.new,
      );

  BeaconContextSlice nextStatus(
    BeaconContextSlice previous, {
    bool Function(T)? isEmpty,
  }) => switch (this) {
    _ContextValue<T>(:final value) =>
      (isEmpty?.call(value) ?? false)
          ? BeaconContextSlice.loadedEmpty
          : BeaconContextSlice.loaded,
    _ContextError<T>(:final error) => previous.failedWith(error),
  };
}

final class _ContextValue<T> extends _ContextResult<T> {
  const _ContextValue(this.value);
  final T value;
}

final class _ContextError<T> extends _ContextResult<T> {
  const _ContextError(this.error);
  final Object error;
}

typedef _OfferRead = ({
  _ContextResult<List<HelpOfferRowRecord>>? all,
  _ContextResult<HelpOfferRowRecord?>? own,
  _ContextResult<Set<String>?>? pendingBackups,
});

/// Forwards read for a Request the screen already holds.
typedef _ForwardsRead = ({
  List<ForwardEdge> myForwards,
  List<ForwardEdge> viewerForwardEdges,
  List<PlaceholderForward> pendingPlaceholderForwards,
  Map<String, List<String>> forwardReasonSlugs,
  Set<String> involvementHelpOfferedIds,
  Set<String> involvementWatchingIds,
  Set<String> involvementOnwardForwarderIds,
  Set<String> involvementRejectedIds,
  bool hasForwardedThisBeaconOnce,
});

class BeaconViewCubit extends Cubit<BeaconViewState> implements RoomHost {
  BeaconViewCubit({
    required String id,
    required Profile myProfile,
    BeaconViewCase? beaconViewCase,
    UiEffectPort? effects,
    this._postMembershipRepository,
  }) : _case = beaconViewCase ?? GetIt.I<BeaconViewCase>(),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(_idToState(id, myProfile)) {
    final seen = _case.pinnedFactsSeenAt(id, myProfile.id);
    if (seen != null) {
      emit(state.copyWith(pinnedFactsSeenAt: seen));
    }
    _forwardChangesSub = _case.forwardChanges.listen(
      _requestFullRefreshFor,
      cancelOnError: false,
    );
    _helpOfferChangesSub = _case.helpOfferChanges.listen(
      (event) => _requestFullRefreshFor(event.beaconId),
      cancelOnError: false,
    );
    _beaconChangesSub = _case.beaconChanges.listen(
      (event) {
        if ((_closingBeacon || _applyingLifecycleStatus) &&
            event is RepositoryEventUpdate<Beacon>) {
          return;
        }
        if (event is RepositoryEventInvalidate<Beacon> ||
            event is RepositoryEventUpdate<Beacon>) {
          _requestFullRefreshFor(event.id);
        }
      },
      cancelOnError: false,
    );
    _beaconRoomRefreshSub = _case.beaconRoomInvalidations.listen(
      _onRoomInvalidation,
      cancelOnError: false,
    );
    _catchUpsSub = _case.catchUps.listen(
      (_) => _requestFullRefresh(),
      cancelOnError: false,
    );
    _blockMarkersSub = _case.blockMarkers.listen(
      (_) => _onBlockMarker(),
      cancelOnError: false,
    );
    _peopleChangesSub = _case.peopleChanges.listen(
      _onPeopleChanged,
      cancelOnError: false,
    );
    _peopleSeenChangesSub = _case.peopleSeenChanges.listen(
      _onPeopleSeen,
      cancelOnError: false,
    );
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () => state.hasError,
      reload: () => unawaited(retryInitialLoad()),
    );
    unawaited(_runFetchWithGate(background: false));
    if (state.loadError != null) {
      _effects.emit(ShowError(state.loadError!));
    }
  }

  final BeaconViewCase _case;

  @override
  String get beaconId => state.beacon.id;

  @override
  Profile get author => state.beacon.author;

  @override
  BeaconStatus get status => state.beacon.status;

  @override
  bool get isAdmissionBlocked => state.isRoomAdmissionBlocked;

  /// Whether the viewer may pin a fact in this room right now
  /// (read by `BeaconViewRoomFactAuthoring`).
  bool get canAddFact => state.canCoordinateInBeaconRoom;

  @override
  bool get coordinationDeniesAdmission =>
      state.myActiveHelpOffer?.coordinationResponse ==
      CoordinationResponseType.notSuitable;

  @override
  RoomCapabilities get capabilities => const RoomCapabilities.request();

  @override
  Stream<void> get changes => stream.map((_) {});

  final UiEffectPort _effects;

  PostMembershipRepository? _postMembershipRepository;

  /// The shown name of whoever made the offer of [offerUserId]; empty when
  /// the offer is not on the page.
  String _offererName(String offerUserId) {
    for (final c in state.helpOffers) {
      if (c.user.id == offerUserId) return c.user.shownName.trim();
    }
    return '';
  }

  void _showSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(
        state.copyWith(
          status: const StateIsSuccess(),
          load: state.hasError ? BeaconViewLoad.loading : state.load,
        ),
      );
    }
  }

  bool _rejectIfDiscussionReadOnly() {
    if (state.beacon.status.allowsDiscussionWrites) return false;
    _effects.emit(const ShowMessage(DiscussionReadOnlyMessage()));
    return true;
  }

  late final StreamSubscription<String> _forwardChangesSub;

  late final StreamSubscription<HelpOfferEvent> _helpOfferChangesSub;

  late final StreamSubscription<RepositoryEvent<Beacon>> _beaconChangesSub;

  late final StreamSubscription<BeaconRoomInvalidation> _beaconRoomRefreshSub;

  late final StreamSubscription<void> _catchUpsSub;

  late final StreamSubscription<void> _blockMarkersSub;

  /// A block marker arrived and the refresh it asked for has not run yet.
  /// That refresh treats a Request it can no longer read as unavailable
  /// instead of keeping the stale page.
  bool _blockRefreshPending = false;

  /// Bumped by each block marker. A refresh that started before the latest
  /// marker drops its results: they may show a Request the block has since
  /// taken away, and the marker's own refresh reports the current state.
  int _blockGeneration = 0;

  // Explicit refreshes can overlap the coalesced invalidation reads. The
  // latest round owns publication; independently reloadable slices have
  // their own sequence so they do not invalidate unrelated results.
  int _contextGeneration = 0;
  int _membershipGeneration = 0;
  int _offersGeneration = 0;
  int _forwardsGeneration = 0;
  int _preapprovalGeneration = 0;
  int _closureGeneration = 0;

  late final StreamSubscription<RealtimeEntityChange> _peopleChangesSub;

  late final StreamSubscription<RealtimeEntityChange> _peopleSeenChangesSub;
  late final ReloadWhenOnline _reloadWhenOnline;

  bool _peopleSeenInFlight = false;

  bool _fetchInProgress = false;
  bool _fetchPending = false;

  /// Refreshes asked for by one hint burst: room kinds name the slices they
  /// changed, null asks for the full Request read (which covers them all).
  late final _refreshRequests = BurstCoalescer<BeaconRoomEntityType?>(
    _flushRefreshRequests,
  );

  bool _closingBeacon = false;

  /// Set while a successful reopen / cancel / close now notifies other
  /// screens and runs its one refresh read, so its own notify does not start
  /// a second full refresh.
  bool _applyingLifecycleStatus = false;

  /// The viewer's own offer, written locally after their action, until a
  /// refetch returns a different slice. A read that still has the pre-action
  /// rows is lag: it must not put the old decline, or the missing offer,
  /// back on the page.
  _OwnOfferOverlay? _ownOfferOverlay;

  /// Last help-offer slice the server actually returned, before that overlay.
  List<HelpOfferRowRecord> _serverOfferRows = const [];

  /// Accepting an invite admits the viewer before the beacon read returns.
  /// A lagging read that still says outsider keeps them inside.
  bool _awaitingOwnMembership = false;

  final Set<BeaconRoomEntityType> _pendingRoomTypes = {};

  /// Team ids whose presence this screen asked for.
  Set<String> _watchedTeam = const {};

  @override
  void onChange(Change<BeaconViewState> change) {
    super.onChange(change);
    final beacon = change.nextState.beacon;
    if (beacon.id.isEmpty) return;
    final team = {
      if (beacon.author.id.isNotEmpty) beacon.author.id,
      for (final p in beacon.admittedHelperUsers) p.id,
    }..remove(change.nextState.myProfile.id);
    if (setEquals(team, _watchedTeam)) return;
    _watchedTeam = team;
    _case.watchTeamPresence(beacon.id, team);
  }

  @override
  Future<void> close() async {
    _refreshRequests.dispose();
    if (_watchedTeam.isNotEmpty) _case.unwatchTeamPresence(state.beacon.id);
    await _forwardChangesSub.cancel();
    await _helpOfferChangesSub.cancel();
    await _beaconChangesSub.cancel();
    await _beaconRoomRefreshSub.cancel();
    await _catchUpsSub.cancel();
    await _blockMarkersSub.cancel();
    await _peopleChangesSub.cancel();
    await _peopleSeenChangesSub.cancel();
    await _reloadWhenOnline.close();
    return super.close();
  }

  void _requestFullRefreshFor(String beaconId) {
    if (beaconId != state.beacon.id) return;
    _requestFullRefresh();
  }

  void _onBlockMarker() {
    _blockGeneration++;
    _blockRefreshPending = true;
    _requestFullRefresh();
  }

  void _requestFullRefresh() {
    if (isClosed) return;
    _refreshRequests.request(null);
  }

  // Drain a hint burst before entering the gate so its remaining hints do not
  // queue a duplicate. A later burst still queues a refresh if one is running.
  void _flushRefreshRequests(Set<BeaconRoomEntityType?> types) {
    if (isClosed) return;
    if (types.contains(null)) {
      if (_fetchInProgress) {
        _fetchPending = true;
        return;
      }
      unawaited(_runFetchWithGate());
      return;
    }
    if (_fetchInProgress) {
      _pendingRoomTypes.addAll(types.nonNulls);
      return;
    }
    unawaited(_runTargetedFetch(types.nonNulls.toSet()));
  }

  /// A `people_seen` frame: the author or a steward opened the People
  /// surface. Stamps only the viewer's own unseen offer; never refetches.
  void _onPeopleSeen(RealtimeEntityChange change) {
    final seenAt = change.peopleSeenAt;
    if (isClosed || change.aggregateId != state.beacon.id || seenAt == null) {
      return;
    }
    final myId = state.myProfile.id;
    var changed = false;
    final offers = state.helpOffers.map((offer) {
      if (offer.user.id != myId ||
          offer.authorSeenAt != null ||
          seenAt.isBefore(offer.createdAt)) {
        return offer;
      }
      changed = true;
      return offer.copyWith(authorSeenAt: seenAt);
    }).toList();
    if (changed) emit(state.copyWith(helpOffers: offers));
  }

  /// Merges refetched offers with local ones by offer user id, keeping the
  /// later non-null `authorSeenAt`; a null server value never clears a local
  /// stamp.
  List<TimelineHelpOffer> _mergeLocalAuthorSeen(
    List<TimelineHelpOffer> fetched,
  ) {
    final local = {
      for (final offer in state.helpOffers)
        if (offer.authorSeenAt != null) offer.user.id: offer.authorSeenAt!,
    };
    return fetched.map((offer) {
      final localSeen = local[offer.user.id];
      final serverSeen = offer.authorSeenAt;
      if (localSeen == null ||
          (serverSeen != null && !localSeen.isAfter(serverSeen))) {
        return offer;
      }
      return offer.copyWith(authorSeenAt: localSeen);
    }).toList();
  }

  void _onPeopleChanged(RealtimeEntityChange change) {
    if (change.kind == RealtimeEntityKind.relationship ||
        _visiblePeopleIds().contains(change.aggregateId)) {
      _requestFullRefresh();
    }
  }

  Future<void> markPeopleSeen() async {
    if (!state.beaconContextLoaded || !state.isAuthorOrSteward) return;
    try {
      await _case.markPeopleSeen(state.beacon.id);
    } catch (error) {
      _showSnackError(error);
    }
  }

  /// The People surface was viewed: marks offers seen as author/steward.
  /// At most one call in flight; stamps `authorSeenAt` locally on success,
  /// re-arms once for offers created after the returned `seenAt`, and
  /// swallows errors silently.
  Future<void> reportPeopleSurfaceViewed() => _reportPeopleSeen(rearm: true);

  Future<void> _reportPeopleSeen({required bool rearm}) async {
    if (isClosed || !state.isAuthorOrSteward || _peopleSeenInFlight) return;
    if (!state.helpOffers.any(_isUnseenOffer)) return;
    _peopleSeenInFlight = true;
    DateTime seenAt;
    try {
      seenAt = await _case.markPeopleSeen(state.beacon.id);
    } catch (_) {
      return;
    } finally {
      _peopleSeenInFlight = false;
    }
    if (isClosed) return;
    emit(
      state.copyWith(
        helpOffers: state.helpOffers
            .map(
              (offer) =>
                  offer.authorSeenAt == null && !offer.createdAt.isAfter(seenAt)
                  ? offer.copyWith(authorSeenAt: seenAt)
                  : offer,
            )
            .toList(),
      ),
    );
    if (rearm && state.helpOffers.any(_isUnseenOffer)) {
      scheduleMicrotask(() => unawaited(_reportPeopleSeen(rearm: false)));
    }
  }

  static bool _isUnseenOffer(TimelineHelpOffer offer) =>
      offer.authorSeenAt == null && !offer.isWithdrawn;

  bool _following = false;

  Future<void> moveToWatching() async {
    if (_following ||
        state.isBeaconMine ||
        state.isHelpOffered ||
        state.inboxStatus != InboxItemStatus.needsMe) {
      return;
    }
    final beaconId = state.beacon.id;
    final accountId = state.myProfile.id;
    final wasForwarded = state.forwardProvenance.totalDistinctSenders > 0;
    _following = true;
    try {
      await _case.setInboxStatus(
        beaconId: beaconId,
        status: InboxItemStatus.watching,
      );
      if (isClosed) return;
      emit(state.copyWith(inboxStatus: InboxItemStatus.watching));
      _effects.emit(
        ShowMessage(
          InboxBeaconMovedMessage(
            beaconId: beaconId,
            toStatus: InboxItemStatus.watching,
          ),
          onUndo: () {
            if (!isClosed) unawaited(stopWatching());
          },
        ),
      );
      if (wasForwarded && accountId.isNotEmpty) {
        final first = await FollowDisclosurePreferences()
            .claimFirstPresentation(
              accountId,
            );
        if (first &&
            !isClosed &&
            state.inboxStatus == InboxItemStatus.watching) {
          emit(state.copyWith(showFollowDisclosure: true));
        }
      }
    } catch (e) {
      _showSnackError(e);
    } finally {
      _following = false;
    }
  }

  void dismissFollowDisclosure() =>
      emit(state.copyWith(showFollowDisclosure: false));

  /// A former Post member leaves the Request chat; the card goes away on the
  /// refresh that follows.
  Future<void> leavePostChat() async {
    try {
      await (_postMembershipRepository ??= GetIt.I<PostMembershipRepository>())
          .postLeave(state.beacon.id);
    } catch (e) {
      _showSnackError(e);
      return;
    }
    _requestFullRefresh();
  }

  Future<void> stopWatching() async {
    if (state.inboxStatus != InboxItemStatus.watching) return;
    try {
      await _case.setInboxStatus(
        beaconId: state.beacon.id,
        status: InboxItemStatus.needsMe,
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          inboxStatus: InboxItemStatus.needsMe,
          showFollowDisclosure: false,
        ),
      );
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> rejectInbox({String message = ''}) async {
    if (state.inboxStatus == null) return;
    try {
      if (state.beacon.kind == BeaconKind.post) {
        // A Post has no author to tell: the old row write.
        await _case.setInboxStatus(
          beaconId: state.beacon.id,
          status: InboxItemStatus.rejected,
          rejectionMessage: message,
        );
        emit(state.copyWith(inboxStatus: InboxItemStatus.rejected));
        return;
      }
      final declined = await _case.cantHelp(
        beaconId: state.beacon.id,
        message: message,
      );
      // Refused (closed before you answered, or you are helping): keep the
      // state the server has.
      if (!declined) return;
      emit(state.copyWith(inboxStatus: InboxItemStatus.rejected));
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> unrejectInbox() async {
    if (state.inboxStatus != InboxItemStatus.rejected) return;
    try {
      if (state.beacon.kind == BeaconKind.post) {
        await _case.setInboxStatus(
          beaconId: state.beacon.id,
          status: InboxItemStatus.needsMe,
        );
      } else if (!await _case.returnToInbox(state.beacon.id)) {
        // Decided anew in another session: show that decision.
        _requestFullRefresh();
        return;
      }
      emit(state.copyWith(inboxStatus: InboxItemStatus.needsMe));
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> delete(String beaconId) async {
    if (state.status == StateStatus.isLoading) return;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.deleteBeacon(beaconId);
      _effects.emit(const NavigateBack());
      emit(state.copyWith(status: const StateIsSuccess()));
    } catch (_) {
      emit(state.copyWith(status: const StateIsSuccess()));
      _effects.emit(
        ShowMessage(
          BeaconDeleteFailedMessage(() => unawaited(delete(beaconId))),
        ),
      );
    }
  }

  Future<BeaconCloseResult?> closeBeacon({
    required bool expectedRequiresReviewWindow,
  }) async {
    if (state.status == StateStatus.isLoading) return null;
    _closingBeacon = true;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final result = await _case.beaconClose(
        beaconId: state.beacon.id,
        expectedRequiresReviewWindow: expectedRequiresReviewWindow,
      );
      _case.notifyBeaconUpdated(
        state.beacon.copyWith(status: result.beaconStatus),
      );
      await _fetchBeaconByIdWithTimeline(
        background: true,
        statusOverride: result.beaconStatus,
      );
      return result;
    } catch (e) {
      _showSnackError(e);
      return null;
    } finally {
      _closingBeacon = false;
      if (!isClosed && state.status == StateStatus.isLoading) {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
    }
  }

  Future<void> cancelBeacon() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.beaconCancel(state.beacon.id);
    } catch (e) {
      // The cancel itself failed: the Request stays as it was.
      _showSnackError(e);
      return;
    }
    // The cancel went through: show it at once, even if the follow-up read
    // fails.
    await _applyLifecycleStatus(BeaconStatus.cancelled);
  }

  Future<void> reopenBeacon() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.beaconReopen(state.beacon.id);
    } catch (e) {
      // The reopen itself failed: the final check stays.
      _showSnackError(e);
      return;
    }
    // The reopen went through: back to coordinating at once, even if the
    // follow-up read fails. The cancelled epoch's snapshot goes.
    await _applyLifecycleStatus(BeaconStatus.open);
  }

  Future<void> closeBeaconNow() async {
    if (state.status == StateStatus.isLoading) return;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.beaconCloseNow(state.beacon.id);
    } catch (e) {
      // The close itself failed: the final check stays.
      _showSnackError(e);
      return;
    }
    // The close went through: show it at once, even if the follow-up read
    // fails. The finished final check's snapshot goes.
    await _applyLifecycleStatus(BeaconStatus.closed);
  }

  /// After a lifecycle mutation that succeeded (reopen, cancel, close now):
  /// applies [status] at once, drops the final-check snapshot, tells other
  /// screens, then runs one quiet refresh read (with its one retry). A failed
  /// read keeps the local status and shows no error.
  Future<void> _applyLifecycleStatus(BeaconStatus status) async {
    if (isClosed) return;
    final updated = state.beacon.copyWith(status: status);
    _closureGeneration++;
    emit(
      state.copyWith(
        beacon: updated,
        closureState: null,
        closureRead: BeaconContextSlice.unresolved,
        status: const StateIsSuccess(),
      ),
    );
    _applyingLifecycleStatus = true;
    try {
      _case.notifyBeaconUpdated(updated);
      await _fetchBeaconByIdWithTimeline(background: true);
    } finally {
      _applyingLifecycleStatus = false;
    }
  }

  /// Reloads the Request after the wrap-up review page closes: Close now or
  /// Return to work there may have changed its lifecycle.
  /// Runs as a background refresh so author HUD actions do not flicker off
  /// and on when the page closes with no change (plain Back).
  Future<void> refreshAfterClosureReview() async {
    try {
      await _fetchBeaconByIdWithTimeline(background: true);
    } catch (e) {
      _showSnackError(e);
    }
  }

  /// Reloads the Request after the viewer answered their author invite on
  /// the page: an accepted invitee lands inside at once instead of
  /// keeping the showcase until realtime catches up.
  ///
  /// [accepted] is the viewer's own «Принять». A decline only reloads.
  Future<void> refreshAfterInviteAnswer({bool accepted = false}) async {
    if (accepted) _noteInviteAccepted();
    await refreshAfterClosureReview();
  }

  /// Refreshes the closure snapshot during final check or on a closed Request.
  Future<void> refreshClosureState() async {
    final status = state.beacon.status;
    if (status != BeaconStatus.reviewOpen && status != BeaconStatus.closed) {
      return;
    }
    final generation = ++_closureGeneration;
    final blockGeneration = _blockGeneration;
    final result = await _ContextResult.capture(
      _case.fetchClosureStateIfReviewOpenOrClosed(
        state.beacon.id,
        status: status,
      ),
    );
    if (!isClosed &&
        generation == _closureGeneration &&
        blockGeneration == _blockGeneration) {
      emit(_withClosure(state, result));
    }
  }

  BeaconViewState _withClosure(
    BeaconViewState current,
    _ContextResult<ClosureState?> result,
  ) => current.copyWith(
    closureRead: result.nextStatus(
      current.closureRead,
      isEmpty: (value) => value == null,
    ),
    closureState: switch (result) {
      _ContextValue<ClosureState?>(:final value) => value,
      _ContextError<ClosureState?>() => current.closureState,
    },
  );

  Future<void> extendReview() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final result = await _case.beaconExtendReview(state.beacon.id);
      await _fetchBeaconByIdWithTimeline();
      final closesAt = DateTime.tryParse(result.closesAt);
      if (!state.hasError && closesAt != null) {
        _effects.emit(ShowMessage(ReviewExtendedMessage(closesAt)));
      }
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> archiveBeacon() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.archiveBeacon(state.beacon.id);
      _effects.emit(const NavigateBack());
      emit(state.copyWith(status: const StateIsSuccess()));
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<HelpOfferSubmission> offerHelp({
    required String message,
    List<String>? helpTypes,
  }) async {
    if (isClosed || !state.beacon.canCommitAsViewer) {
      return HelpOfferRefused.closed;
    }
    final wasAlreadyHelpOffered = state.isHelpOffered;
    final wasEnoughHelp = state.beacon.status == BeaconStatus.enoughHelp;
    emit(state.copyWith(status: StateStatus.isLoading));
    final bool accepted;
    try {
      accepted = await _case.forwardOfferHelp(
        beaconId: state.beacon.id,
        message: message,
        helpTypes: helpTypes,
        notifyHelpOfferListeners: !wasAlreadyHelpOffered,
      );
    } catch (e) {
      _showSnackError(e);
      // The offer may have raced the author (final check, close): show the
      // Request as it is now, so the page matches the message.
      if (!isClosed) await _fetchBeaconByIdWithTimeline(background: true);
      if (!state.beacon.canCommitAsViewer ||
          e is RemoteApiException &&
              e.code == HelpOfferRefused.closedError.code) {
        return HelpOfferRefused.closed;
      }
      return HelpOfferRefused(
        error: e is LocalizableException ? e : null,
        canRetry: e is! RequestTimeoutException,
      );
    }
    if (!accepted) {
      if (!isClosed) emit(state.copyWith(status: const StateIsSuccess()));
      return const HelpOfferRefused();
    }
    if (!wasAlreadyHelpOffered) {
      reportNotificationMoment(NotificationOfferTrigger.helpOffered);
    }
    if (isClosed) return const HelpOfferAccepted();
    // The write succeeded. Show that offer now; a refetch that still has
    // the withdrawn row is behind the write.
    _publishOwnOffer(
      _ownOfferRow(
        message: message,
        helpTypes: helpTypes,
        offerKind: wasEnoughHelp
            ? TimelineHelpOffer.offerKindBackup
            : TimelineHelpOffer.offerKindRegular,
      ),
    );
    await _fetchBeaconByIdWithTimeline();
    if (!state.hasError && !wasAlreadyHelpOffered) {
      _effects.emit(
        ShowMessage(
          wasEnoughHelp
              ? const BackupOfferSentMessage()
              : HelpOfferSentMessage(state.beacon.author.shownName),
        ),
      );
    }
    return const HelpOfferAccepted();
  }

  Future<void> withdraw({
    required String message,
    required String withdrawReason,
  }) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.forwardWithdraw(
        beaconId: state.beacon.id,
        message: message,
        withdrawReason: withdrawReason,
      );
      if (isClosed) return;
      // The offer is gone: do not splice the local one back over this read.
      _ownOfferOverlay = null;
      await _fetchBeaconByIdWithTimeline();
      if (!state.hasError) {
        _effects.emit(const ShowMessage(MovedToInboxMessage()));
      }
    } catch (e) {
      _showSnackError(e);
    }
  }

  /// Updates coordination response optimistically; a failure refreshes state
  /// and shows the error. Never throws.
  Future<void> setCoordinationResponse({
    required String offerUserId,
    required int responseType,
    required bool inviteToRoom,
    required bool removeFromRoom,
  }) async {
    final effectiveInviteToRoom =
        inviteToRoom &&
        CoordinationResponseType.allowsInviteToRoomForResponseType(
          responseType,
        );
    final response = coordinationResponseFromSmallint(responseType);
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId)
          c.copyWith(
            coordinationResponse: response,
            roomAccess: patchedHelpOfferRoomAccess(
              current: c.roomAccess,
              inviteToRoom: effectiveInviteToRoom,
              removeFromRoom: removeFromRoom,
            ),
          )
        else
          c,
    ];
    final optimisticParticipants = applyCoordinationRoomParticipantPatch(
      participants: state.roomParticipants,
      offerUserId: offerUserId,
      inviteToRoom: effectiveInviteToRoom,
      removeFromRoom: removeFromRoom,
    );
    emit(
      state.copyWith(
        helpOffers: optimisticOffers,
        roomParticipants: optimisticParticipants,
      ),
    );
    try {
      await _case.setCoordinationResponse(
        beaconId: state.beacon.id,
        offerUserId: offerUserId,
        responseType: responseType,
        inviteToRoom: effectiveInviteToRoom,
        removeFromRoom: removeFromRoom,
      );
      unawaited(_fetchBeaconByIdWithTimeline());
    } catch (e) {
      await _fetchBeaconByIdWithTimeline();
      if (!isClosed) _showSnackError(e);
    }
  }

  /// Overview confirms against the latest context before sending the same
  /// admission operation as People. People keeps its optimistic feedback.
  Future<void> acceptHelpOffer({
    required String offerUserId,
    bool fromOverview = false,
  }) => _runHelpOfferDecision(
    offerUserId: offerUserId,
    action: HelpOfferReviewAction.accept,
    fromOverview: fromOverview,
    submit: (beaconId) => _case.acceptHelpOffer(
      beaconId: beaconId,
      offerUserId: offerUserId,
    ),
    confirmed: HelpOfferAcceptedMessage.new,
    optimistic: () => _optimisticallyAcceptHelpOffer(offerUserId),
  );

  void _optimisticallyAcceptHelpOffer(String offerUserId) {
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId)
          c.copyWith(
            coordinationResponse: CoordinationResponseType.useful,
            roomAccess: patchedHelpOfferRoomAccess(
              current: c.roomAccess,
              inviteToRoom: true,
              removeFromRoom: false,
            ),
            admissionAction: HelpOfferAdmissionAction.accept,
          )
        else
          c,
    ];
    final optimisticParticipants = applyCoordinationRoomParticipantPatch(
      participants: state.roomParticipants,
      offerUserId: offerUserId,
      inviteToRoom: true,
      removeFromRoom: false,
    );
    emit(
      state.copyWith(
        helpOffers: optimisticOffers,
        roomParticipants: optimisticParticipants,
      ),
    );
  }

  /// Updates [offerUserId]'s role label optimistically. Returns `true` on
  /// success; a failure refreshes state, shows the error and returns `false`.
  /// Never throws.
  Future<bool> setRoleLabel({
    required String offerUserId,
    required String roleLabel,
  }) async {
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId) c.copyWith(roleLabel: roleLabel) else c,
    ];
    final optimisticParticipants = [
      for (final p in state.roomParticipants)
        if (p.userId == offerUserId) p.copyWith(roleLabel: roleLabel) else p,
    ];
    emit(
      state.copyWith(
        helpOffers: optimisticOffers,
        roomParticipants: optimisticParticipants,
      ),
    );
    try {
      await _case.setRoleLabel(
        beaconId: state.beacon.id,
        offerUserId: offerUserId,
        roleLabel: roleLabel,
      );
      unawaited(_fetchBeaconByIdWithTimeline());
      return true;
    } catch (e) {
      await _fetchBeaconByIdWithTimeline();
      if (!isClosed) _showSnackError(e);
      return false;
    }
  }

  Future<void> declineHelpOffer({
    required String offerUserId,
    required String reason,
    bool fromOverview = false,
  }) {
    final trimmedReason = reason.trim();
    return _runHelpOfferDecision(
      offerUserId: offerUserId,
      action: HelpOfferReviewAction.decline,
      fromOverview: fromOverview,
      submit: (beaconId) => _case.declineHelpOffer(
        beaconId: beaconId,
        offerUserId: offerUserId,
        reason: trimmedReason,
      ),
      confirmed: HelpOfferDeclinedMessage.new,
      optimistic: () =>
          _optimisticallyDeclineHelpOffer(offerUserId, trimmedReason),
    );
  }

  void _optimisticallyDeclineHelpOffer(
    String offerUserId,
    String trimmedReason,
  ) {
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId)
          c.copyWith(
            coordinationResponse: CoordinationResponseType.notSuitable,
            admissionAction: HelpOfferAdmissionAction.decline,
            lastDeclineReason: trimmedReason,
          )
        else
          c,
    ];
    emit(state.copyWith(helpOffers: optimisticOffers));
  }

  Future<void> keepHelpOfferOnStandby({required String offerUserId}) =>
      _runHelpOfferDecision(
        offerUserId: offerUserId,
        action: HelpOfferReviewAction.keepStandby,
        fromOverview: true,
        submit: (beaconId) => _case.keepHelpOfferStandby(
          beaconId: beaconId,
          offerUserId: offerUserId,
        ),
      );

  Future<void> _runHelpOfferDecision({
    required String offerUserId,
    required HelpOfferReviewAction action,
    required bool fromOverview,
    required Future<void> Function(String beaconId) submit,
    LocalizableMessage Function(String name)? confirmed,
    void Function()? optimistic,
  }) async {
    if (isClosed || state.offerDecisionInFlight != null) return;
    final beaconId = state.beacon.id;
    if (fromOverview) {
      final offer = state.helpOffers
          .where((offer) => offer.user.id == offerUserId)
          .firstOrNull;
      if (offer == null) return;
      final primary = state.primaryHelpOfferDecision(offer);
      if (primary == null ||
          (action != primary && action != HelpOfferReviewAction.decline)) {
        return;
      }
      emit(state.copyWith(offerDecisionInFlight: offerUserId));
    } else {
      optimistic?.call();
    }
    final offerer = _offererName(offerUserId);
    try {
      await submit(beaconId);
      if (isClosed) return;
      if (confirmed != null) _effects.emit(ShowMessage(confirmed(offerer)));
      if (action == HelpOfferReviewAction.keepStandby) {
        // Standby only changes offer review. Publish the roster without
        // waiting for unrelated context slices or their refresh generations.
        await _refreshHelpOffers(beaconId);
      } else if (fromOverview) {
        await _fetchBeaconByIdWithTimeline(background: true);
      } else {
        unawaited(_fetchBeaconByIdWithTimeline());
      }
    } catch (error) {
      if (isClosed) return;
      await _fetchBeaconByIdWithTimeline(background: fromOverview);
      if (isClosed) return;
      if (fromOverview) {
        _effects.emit(
          ShowError(
            error,
            onRetry: () {
              if (isClosed || state.beacon.id != beaconId) return;
              unawaited(
                _runHelpOfferDecision(
                  offerUserId: offerUserId,
                  action: action,
                  fromOverview: true,
                  submit: submit,
                  confirmed: confirmed,
                ),
              );
            },
          ),
        );
      } else {
        _showSnackError(error);
      }
    } finally {
      if (fromOverview && !isClosed) {
        emit(state.copyWith(offerDecisionInFlight: null));
      }
    }
  }

  /// Removes [offerUserId] from the room optimistically; a refusal restores
  /// the People tab before the error shows. Never throws.
  Future<void> removeFromRoom({
    required String offerUserId,
    required String reason,
  }) async {
    final trimmedReason = reason.trim();
    final previousOffers = state.helpOffers;
    final previousParticipants = state.roomParticipants;
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId)
          c.copyWith(
            roomAccess: patchedHelpOfferRoomAccess(
              current: c.roomAccess,
              inviteToRoom: false,
              removeFromRoom: true,
            ),
            admissionAction: HelpOfferAdmissionAction.remove,
            lastRemoveReason: trimmedReason,
          )
        else
          c,
    ];
    final optimisticParticipants = applyCoordinationRoomParticipantPatch(
      participants: state.roomParticipants,
      offerUserId: offerUserId,
      inviteToRoom: false,
      removeFromRoom: true,
    );
    emit(
      state.copyWith(
        helpOffers: optimisticOffers,
        roomParticipants: optimisticParticipants,
      ),
    );
    try {
      await _case.removeFromRoom(
        beaconId: state.beacon.id,
        offerUserId: offerUserId,
        reason: trimmedReason,
      );
      unawaited(_fetchBeaconByIdWithTimeline());
    } catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          helpOffers: previousOffers,
          roomParticipants: previousParticipants,
        ),
      );
      _showSnackError(e);
      unawaited(_fetchBeaconByIdWithTimeline());
    }
  }

  /// Ends [offerUserId]'s participation optimistically. A refusal (e.g. the
  /// author closed the Request first) restores the People tab before
  /// the error shows; the call itself never throws.
  Future<void> releaseCommitment({
    required String offerUserId,
    required String reason,
  }) async {
    final trimmedReason = reason.trim();
    final previousOffers = state.helpOffers;
    final previousParticipants = state.roomParticipants;
    final optimisticOffers = [
      for (final c in state.helpOffers)
        if (c.user.id == offerUserId)
          c.copyWith(
            stakeState: CommitmentStakeState.released,
            roomAccess: patchedHelpOfferRoomAccess(
              current: c.roomAccess,
              inviteToRoom: false,
              removeFromRoom: true,
            ),
            admissionAction: HelpOfferAdmissionAction.remove,
            lastRemoveReason: trimmedReason,
          )
        else
          c,
    ];
    final optimisticParticipants = applyCoordinationRoomParticipantPatch(
      participants: state.roomParticipants,
      offerUserId: offerUserId,
      inviteToRoom: false,
      removeFromRoom: true,
    );
    emit(
      state.copyWith(
        helpOffers: optimisticOffers,
        roomParticipants: optimisticParticipants,
      ),
    );
    try {
      await _case.releaseCommitment(
        beaconId: state.beacon.id,
        offerUserId: offerUserId,
        reason: trimmedReason,
      );
      unawaited(_fetchBeaconByIdWithTimeline());
    } catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          helpOffers: previousOffers,
          roomParticipants: previousParticipants,
        ),
      );
      _showSnackError(e);
      unawaited(_fetchBeaconByIdWithTimeline());
    }
  }

  Future<void> publishBeacon() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.publishBeacon(state.beacon.id);
      reportNotificationMoment(NotificationOfferTrigger.requestShared);
      await _fetchBeaconByIdWithTimeline();
    } catch (e) {
      _showSnackError(e);
    }
  }

  /// Sets the lifecycle status; returns whether the server took it.
  Future<bool> setBeaconStatus(
    BeaconStatus status,
  ) async {
    final statusAtSubmission = state.beacon.status;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.setBeaconStatus(
        beaconId: state.beacon.id,
        status: status.smallintValue,
      );
      await _fetchBeaconByIdWithTimeline();
      return true;
    } catch (e) {
      _showSnackError(e);
      // A server update may already have replaced the stale lifecycle while
      // this write was in flight. Still show the rejection, but reuse that read.
      if (!isClosed &&
          e is RemoteApiException &&
          e.code?.trim() == kStaleBeaconStatusCode &&
          state.beacon.status == statusAtSubmission) {
        await _fetchBeaconByIdWithTimeline(background: true);
      }
      return false;
    }
  }

  /// «Decline remaining offers»: one server call that declines every
  /// offer still waiting, with one [reason] each declined person sees
  /// privately. Returns how many were declined, or null on failure (the error
  /// is shown).
  Future<int?> declineRemainingOffers({required String reason}) async {
    try {
      final declined = await _case.declineRemainingHelpOffers(
        beaconId: state.beacon.id,
        reason: reason.trim(),
      );
      await _fetchBeaconByIdWithTimeline();
      if (!isClosed) {
        _effects.emit(ShowMessage(RemainingOffersDeclinedMessage(declined)));
      }
      return declined;
    } catch (e) {
      await _fetchBeaconByIdWithTimeline();
      if (!isClosed) _showSnackError(e);
      return null;
    }
  }

  /// Run one stream-triggered full refresh under the concurrency gate.
  ///
  /// At most one gate-guarded fetch runs at a time. If a second invalidation
  /// arrives while one is in flight, the flag is set and a follow-up fetch
  /// starts once the current one finishes. Explicit callers (offerHelp, withdraw,
  /// etc.) call [_fetchBeaconByIdWithTimeline] directly — they already hold
  /// the "source of truth" guarantee because they run after the mutation.
  Future<void> _runFetchWithGate({bool background = true}) async {
    _fetchInProgress = true;
    _fetchPending = false;
    _pendingRoomTypes.clear();
    final afterBlock = _blockRefreshPending;
    _blockRefreshPending = false;
    try {
      await _fetchBeaconByIdWithTimeline(
        background: background,
        afterBlock: afterBlock,
      );
    } finally {
      _fetchInProgress = false;
      if (!isClosed) {
        if (_fetchPending) {
          unawaited(_runFetchWithGate());
        } else if (_pendingRoomTypes.isNotEmpty) {
          final next = {..._pendingRoomTypes};
          _pendingRoomTypes.clear();
          unawaited(_runTargetedFetch(next));
        }
      }
    }
  }

  void _onRoomInvalidation(BeaconRoomInvalidation inv) {
    if (isClosed || inv.beaconId != state.beacon.id) return;
    // `beacon` updates already full-refresh through beaconChanges.
    if (inv.entityType == BeaconRoomEntityType.roomState) return;
    // Room kinds with request_detail impact must also converge the beacon
    // lifecycle and its derived header context, not just the room slices.
    if (inv.entityType == BeaconRoomEntityType.coordinationItem ||
        inv.entityType == BeaconRoomEntityType.participant ||
        inv.entityType == BeaconRoomEntityType.helpOffer) {
      _requestFullRefresh();
      return;
    }
    _refreshRequests.request(inv.entityType);
  }

  Future<void> _runTargetedFetch(Set<BeaconRoomEntityType> types) async {
    if (types.isEmpty) return;
    _fetchInProgress = true;
    try {
      await _fetchForEntityTypes(types);
    } on Object catch (_) {
      // Keep the usable snapshot. A later hint, catch-up, or manual action
      // retries targeted background convergence without a duplicate UI effect.
    } finally {
      _fetchInProgress = false;
      if (!isClosed) {
        if (_fetchPending) {
          unawaited(_runFetchWithGate());
        } else if (_pendingRoomTypes.isNotEmpty) {
          final next = {..._pendingRoomTypes};
          _pendingRoomTypes.clear();
          unawaited(_runTargetedFetch(next));
        }
      }
    }
  }

  Future<void> _fetchForEntityTypes(Set<BeaconRoomEntityType> types) async {
    final beaconId = state.beacon.id;
    var needActivity = false;
    var needParticipants = false;
    var needHelpOffers = false;
    var needRoomState = false;
    var needFactCards = false;
    for (final t in types) {
      if (t == BeaconRoomEntityType.roomMessage) {
        needActivity = true;
        needRoomState = true;
      } else if (t == BeaconRoomEntityType.roomSeenPeer) {
        // Peer read-presence only; no request_detail refetch.
      } else if (t == BeaconRoomEntityType.activityEvent) {
        needActivity = true;
        needRoomState = true;
      } else if (t == BeaconRoomEntityType.participant) {
        needParticipants = true;
        needHelpOffers = true;
        needRoomState = true;
      } else if (t == BeaconRoomEntityType.helpOffer) {
        needParticipants = true;
        needHelpOffers = true;
      } else if (t == BeaconRoomEntityType.factCard) {
        needFactCards = true;
      } else if (t == BeaconRoomEntityType.coordinationItem) {
        needRoomState = true;
        needActivity = true;
      }
    }
    await Future.wait([
      if (needActivity) _refreshRoomActivityEvents(beaconId),
      if (needParticipants) _refreshRoomParticipants(beaconId),
      if (needHelpOffers) _refreshHelpOffers(beaconId),
      if (needRoomState) _refreshBeaconRoomCue(beaconId),
      if (needFactCards) _refreshFactCards(beaconId),
    ]);
  }

  Future<void> _refreshRoomActivityEvents(String beaconId) async {
    final events = await _case.fetchRoomActivityEvents(beaconId);
    if (!isClosed) emit(state.copyWith(roomActivityEvents: events));
  }

  /// Retry only the People slice that failed, leaving the other rows in place.
  Future<void> retryPeopleMembership() => _refreshRoomParticipants(beaconId);

  Future<void> retryPeopleOffers() => _refreshHelpOffers(beaconId);

  Future<void> _refreshRoomParticipants(String beaconId) async {
    final generation = ++_membershipGeneration;
    final blockGeneration = _blockGeneration;
    final result = await _ContextResult.capture(
      _case.fetchRoomParticipants(beaconId),
    );
    if (!isClosed &&
        generation == _membershipGeneration &&
        blockGeneration == _blockGeneration &&
        beaconId == state.beacon.id) {
      emit(_withMembership(state, result));
    }
  }

  BeaconViewState _withMembership(
    BeaconViewState current,
    _ContextResult<List<BeaconParticipant>> result,
  ) => switch (result) {
    _ContextValue<List<BeaconParticipant>>(:final value) => current.copyWith(
      roomParticipants: value,
      roomParticipantsLoaded: true,
      membershipRead: result.nextStatus(
        current.membershipRead,
        isEmpty: (rows) => rows.isEmpty,
      ),
    ),
    _ContextError<List<BeaconParticipant>>(:final error) => current.copyWith(
      membershipRead: current.membershipRead.failedWith(error),
    ),
  };

  Future<void> _refreshHelpOffers(String beaconId) async {
    final generation = ++_offersGeneration;
    final blockGeneration = _blockGeneration;
    final beacon = state.beacon;
    final result = await _readOffers(beacon, state.myProfile.id);
    if (!isClosed &&
        generation == _offersGeneration &&
        blockGeneration == _blockGeneration &&
        beaconId == state.beacon.id) {
      emit(_withOffers(state, beacon, result));
    }
  }

  Future<_OfferRead> _readOffers(Beacon beacon, String viewerId) async {
    final isAuthor = beacon.author.id == viewerId;
    final all = beacon.canReadInvolvement
        ? _ContextResult.capture(
            _case.fetchHelpOffersWithCoordination(beaconId: beacon.id),
          )
        : null;
    // Outside involvement, only the own projection is authorized. While
    // new offers are possible, read it independently so a busy roster does
    // not force us to guess whether the viewer may offer. Otherwise the
    // authorized roster already includes the viewer's row.
    final own =
        !isAuthor &&
            (!beacon.canReadInvolvement ||
                (beacon.accessLevel != null &&
                    beacon.allowsNewHelpOfferAsNonAuthor))
        ? _ContextResult.capture(_case.fetchMyHelpOffer(beacon.id))
        : null;
    final roster = await all;
    final mine = await own;
    final pendingBackups =
        isAuthor &&
            roster is _ContextValue<List<HelpOfferRowRecord>> &&
            roster.value.any(
              (row) => row.offerKind == TimelineHelpOffer.offerKindBackup,
            )
        ? await _ContextResult.capture(_case.pendingBackupOfferers(beacon.id))
        : null;
    return (all: roster, own: mine, pendingBackups: pendingBackups);
  }

  BeaconViewState _withOffers(
    BeaconViewState current,
    Beacon beacon,
    _OfferRead result, {
    bool includeTimeline = false,
  }) {
    final all = result.all;
    final own = result.own;
    final myId = current.myProfile.id;
    final roster = switch (all) {
      _ContextValue<List<HelpOfferRowRecord>>(:final value) => value,
      _ContextError<List<HelpOfferRowRecord>>() => _serverOfferRows,
      null => const <HelpOfferRowRecord>[],
    };
    final remote = own == null
        ? roster
        : [
            for (final row in roster)
              if (row.userId != myId) row,
            if (own case _ContextValue<HelpOfferRowRecord?>(
              value: final value?,
            ))
              value,
            if (own is _ContextError<HelpOfferRowRecord?>)
              for (final row in _serverOfferRows)
                if (row.userId == myId) row,
          ];
    final ownRead =
        own?.nextStatus(current.ownOfferRead, isEmpty: (row) => row == null) ??
        (beacon.author.id == myId
            ? BeaconContextSlice.loadedEmpty
            : all?.nextStatus(
                    current.ownOfferRead,
                    isEmpty: (rows) => !rows.any((row) => row.userId == myId),
                  ) ??
                  BeaconContextSlice.unresolved);
    final applied = _applyOfferRows(remote);
    return current.copyWith(
      helpOffers: applied.helpOffers,
      pendingBackupOfferers: switch (result.pendingBackups) {
        _ContextValue<Set<String>?>(:final value) => value,
        _ when all is _ContextError<List<HelpOfferRowRecord>> =>
          current.pendingBackupOfferers,
        _ => null,
      },
      backupOfferAttentionFailed: all is _ContextError<List<HelpOfferRowRecord>>
          ? current.backupOfferAttentionFailed
          : result.pendingBackups is _ContextError<Set<String>?>,
      isHelpOffered: applied.isHelpOffered,
      offersRead:
          all?.nextStatus(
            current.offersRead,
            isEmpty: (rows) => rows.isEmpty,
          ) ??
          BeaconContextSlice.unresolved,
      ownOfferRead: ownRead,
      timeline: includeTimeline
          ? (<TimelineEntry>[
              for (final offer in applied.rows)
                ...helpOfferRowsToTimelineEntries(beacon: beacon, row: offer),
              if (beacon.statusChangedAt != null)
                TimelineBeaconCoordinationStatusChanged(
                  author: beacon.author,
                  status: beacon.status,
                  at: beacon.statusChangedAt!,
                ),
              TimelineCreation(
                author: beacon.author,
                createdAt: beacon.createdAt,
              ),
            ]..sort())
          : current.timeline,
    );
  }

  /// [pending] is a lookup already in flight (the load starts it with its
  /// other reads, so it adds no round trip).
  Future<void> _refreshLatestUpdateReaders(
    String beaconId, {
    Future<List<RoomReadWatermark>>? pending,
  }) async {
    final readers = await (pending ?? _case.fetchLatestUpdateReaders(beaconId));
    if (!isClosed && beaconId == state.beacon.id) {
      emit(state.copyWith(latestUpdateReaders: readers));
    }
  }

  void _markLatestUpdateSeen() {
    final update = state.beaconRoomCue;
    if (update == null) return;
    unawaited(
      _case.markLatestUpdateSeen(
        beacon: state.beacon,
        viewerId: state.myProfile.id,
        update: update,
        participants: state.roomParticipants,
      ),
    );
  }

  Future<void> _refreshBeaconRoomCue(String beaconId) async {
    unawaited(_refreshLatestUpdateReaders(beaconId));
    final cue = await _case.fetchRoomStateIfAllowed(beaconId);
    if (!isClosed && cue != null) {
      emit(
        state.copyWith(
          beaconRoomCue: newestRoomState(state.beaconRoomCue, cue),
        ),
      );
      _markLatestUpdateSeen();
    }
  }

  /// Refetch room cue after local mutations (echo-suppressed on WS).
  /// [savedCurrentLine] and its [savedRevision] (the server's answer to a
  /// save, or the newer line a refused save reported) are shown at
  /// once, before the refetch.
  Future<void> refreshBeaconRoomCue({
    String? savedCurrentLine,
    int? savedRevision,
  }) async {
    if (isClosed) return;
    final trimmed = savedCurrentLine?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      final cue = state.beaconRoomCue;
      emit(
        state.copyWith(
          beaconRoomCue:
              cue?.copyWith(
                currentLine: trimmed,
                currentLineRevision: savedRevision ?? cue.currentLineRevision,
              ) ??
              BeaconRoomState(
                beaconId: state.beacon.id,
                updatedAt: DateTime.now().toUtc(),
                currentLine: trimmed,
                currentLineRevision: savedRevision ?? 0,
              ),
        ),
      );
    }
    await _refreshBeaconRoomCue(state.beacon.id);
  }

  /// Re-reads the fact list after a write made outside this cubit (Save to
  /// my facts), so `savedByMe` follows.
  Future<void> refreshFactCards() => _refreshFactCards(state.beacon.id);

  Future<void> _refreshFactCards(String beaconId) async {
    final cards = await _case.fetchFactCards(beaconId);
    if (isClosed) return;
    _hydratePinnedFactsSeen(beaconId, cards);
    emit(
      state.copyWith(
        factCards: cards,
        pinnedFactsSeenAt: _case.pinnedFactsSeenAt(
          beaconId,
          state.myProfile.id,
        ),
      ),
    );
  }

  void _hydratePinnedFactsSeen(String beaconId, List<BeaconFactCard> cards) {
    _case.baselinePinnedFactsIfNeeded(
      beaconId: beaconId,
      userId: state.myProfile.id,
      facts: cards,
    );
  }

  void markPinnedFactsSeen() {
    _case.markPinnedFactsSeen(
      beaconId: state.beacon.id,
      userId: state.myProfile.id,
      facts: state.factCards,
    );
    if (isClosed) return;
    emit(
      state.copyWith(
        pinnedFactsSeenAt: _case.pinnedFactsSeenAt(
          state.beacon.id,
          state.myProfile.id,
        ),
      ),
    );
  }

  Future<void> correctFact({
    required String factCardId,
    required String newText,
    String? attachmentsJson,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.correctFact(
        beaconId: state.beacon.id,
        factCardId: factCardId,
        newText: newText,
        baseRevisionSeq: _factRevisionSeq(factCardId),
        attachmentsJson: attachmentsJson,
      );
      await _refreshFactCards(state.beacon.id);
      _effects.emit(const ShowMessage(BeaconFactEditSuccessMessage()));
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// Revision the user edited from; the server rejects a stale one.
  int _factRevisionSeq(String factCardId) =>
      state.factCards
          .where((f) => f.id == factCardId)
          .firstOrNull
          ?.revisionSeq ??
      1;

  Future<void> removeFact({required String factCardId}) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.removeFact(
        beaconId: state.beacon.id,
        factCardId: factCardId,
      );
      await _refreshFactCards(state.beacon.id);
      _effects.emit(const ShowMessage(BeaconFactRemoveSuccessMessage()));
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> setFactVisibility({
    required String factCardId,
    required int visibility,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.setFactVisibility(
        beaconId: state.beacon.id,
        factCardId: factCardId,
        visibility: visibility,
      );
      await _refreshFactCards(state.beacon.id);
      _effects.emit(const ShowMessage(BeaconFactVisibilitySuccessMessage()));
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// The Add-fact message that was posted but not pinned: Pin again with the
  /// same content pins this message instead of posting a copy.
  ({String body, List<RoomPendingUpload> uploads, String messageId})?
  _unpinnedFactPost;

  Future<bool> pinFactFromComposer({
    required String messageBody,
    required String factText,
    required int visibility,
    List<RoomPendingUpload> uploads = const [],
  }) async {
    if (_rejectIfDiscussionReadOnly()) return false;
    final kept = _unpinnedFactPost;
    final postedMessageId =
        kept != null &&
            kept.body == messageBody &&
            _sameUploads(kept.uploads, uploads)
        ? kept.messageId
        : null;
    try {
      await _case.pinFactFromComposer(
        beaconId: state.beacon.id,
        messageBody: messageBody,
        factText: factText,
        visibility: visibility,
        uploads: uploads,
        postedMessageId: postedMessageId,
      );
    } on BeaconFactPinAfterMessageException catch (e) {
      // A refusal the server stands by (the message is gone, not allowed)
      // fails the same way on that message again: Pin again posts afresh.
      _unpinnedFactPost = e.cause is RemoteApiException
          ? null
          : (
              body: messageBody,
              uploads: List.unmodifiable(uploads),
              messageId: e.messageId,
            );
      _effects.emit(const ShowMessage(BeaconFactPinMessageKeptMessage()));
      return false;
    } on BeaconFactAlreadyPinnedException {
      // Someone else's fact is on the posted message (review r1 #4): show it
      // and post afresh next time.
      _unpinnedFactPost = null;
      await _refreshFactCards(state.beacon.id);
      _effects.emit(const ShowMessage(BeaconFactPinTakenMessage()));
      return false;
    } on Object catch (e) {
      _unpinnedFactPost = null;
      _showSnackError(e);
      return false;
    }
    _unpinnedFactPost = null;
    await _refreshFactCards(state.beacon.id);
    _effects.emit(const ShowMessage(BeaconFactPinSuccessMessage()));
    return true;
  }

  /// The Add-fact form closed: a later form posts its own message.
  void forgetUnpinnedFactPost() => _unpinnedFactPost = null;

  static bool _sameUploads(
    List<RoomPendingUpload> a,
    List<RoomPendingUpload> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// Shows [row] as the viewer's offer immediately. A later read that still
  /// matches the pre-write slice keeps [row]; any other slice replaces it.
  void _publishOwnOffer(HelpOfferRowRecord row, {Beacon? beacon}) {
    if (isClosed) return;
    _ownOfferOverlay = _OwnOfferOverlay(
      baseline: List<HelpOfferRowRecord>.of(_serverOfferRows),
      row: row,
    );
    final applied = _applyOfferRows(_serverOfferRows);
    emit(
      state.copyWith(
        beacon: beacon ?? state.beacon,
        helpOffers: applied.helpOffers,
        isHelpOffered: applied.isHelpOffered,
        ownOfferRead: BeaconContextSlice.loaded,
      ),
    );
  }

  /// Accept puts the viewer inside as an admitted helper before the refresh
  /// returns. The help-offer slice is the slow part.
  void _noteInviteAccepted() {
    if (isClosed) return;
    final level = state.beacon.accessLevel;
    final outside = level != null && !level.isMember;
    if (outside) _awaitingOwnMembership = true;
    _publishOwnOffer(
      _ownOfferRow(
        message: '',
        offerKind: state.beacon.status == BeaconStatus.enoughHelp
            ? TimelineHelpOffer.offerKindBackup
            : TimelineHelpOffer.offerKindRegular,
        admitted: true,
      ),
      beacon: outside
          ? state.beacon.copyWith(
              accessLevel: BeaconAccessLevel.member,
              accessReasons:
                  state.beacon.accessReasons | BeaconAccessReason.admitted.bit,
            )
          : null,
    );
  }

  Beacon _beaconKeepingLocalMembership(Beacon fetched) {
    if (!_awaitingOwnMembership) return fetched;
    final level = fetched.accessLevel;
    if (level == null || level.isMember) {
      _awaitingOwnMembership = false;
      return fetched;
    }
    return fetched.copyWith(
      accessLevel: BeaconAccessLevel.member,
      accessReasons: fetched.accessReasons | BeaconAccessReason.admitted.bit,
    );
  }

  HelpOfferRowRecord _ownOfferRow({
    required String message,
    required int offerKind,
    List<String>? helpTypes,
    bool admitted = false,
  }) {
    final now = DateTime.now().toUtc();
    return (
      beaconId: state.beacon.id,
      userId: state.myProfile.id,
      user: state.myProfile,
      message: message,
      helpType: helpTypes == null || helpTypes.isEmpty
          ? null
          : helpTypes.join(','),
      roleLabel: null,
      status: 0,
      withdrawReason: null,
      createdAt: now,
      updatedAt: now,
      editedAt: null,
      responseType: admitted
          ? CoordinationResponseType.useful.smallintValue
          : null,
      responseUpdatedAt: admitted ? now : null,
      responseAuthorUserId: admitted ? state.beacon.author.id : null,
      roomAccess: admitted ? RoomAccessBits.admitted : null,
      admissionAction: admitted
          ? HelpOfferAdmissionAction.accept.smallintValue
          : null,
      lastDeclineReason: null,
      lastRemoveReason: null,
      stakeState: admitted
          ? CommitmentStakeState.acknowledged.index
          : CommitmentStakeState.offered.index,
      offerKind: offerKind,
      isDirectAuthorForward: false,
      authorSeenAt: null,
      backupDecisionPending: null,
    );
  }

  ({
    List<TimelineHelpOffer> helpOffers,
    bool isHelpOffered,
    List<HelpOfferRowRecord> rows,
  })
  _applyOfferRows(List<HelpOfferRowRecord> remote) {
    final rows = _reconcileOfferRows(remote);
    _serverOfferRows = List<HelpOfferRowRecord>.of(remote);
    final myId = state.myProfile.id;
    return (
      helpOffers: _mergeLocalAuthorSeen(timelineHelpOffersFromRemote(rows)),
      isHelpOffered: rows.any(
        (offer) =>
            HelpOfferStatus.tryFromInt(offer.status) ==
                HelpOfferStatus.active &&
            offer.userId == myId,
      ),
      rows: rows,
    );
  }

  List<HelpOfferRowRecord> _reconcileOfferRows(
    List<HelpOfferRowRecord> remote,
  ) {
    final overlay = _ownOfferOverlay;
    if (overlay == null) return remote;
    if (!_sameOfferRows(remote, overlay.baseline)) {
      _ownOfferOverlay = null;
      return remote;
    }
    final myId = overlay.row.userId;
    return [
      for (final row in remote)
        if (row.userId != myId) row,
      overlay.row,
    ];
  }

  bool _sameOfferRows(List<HelpOfferRowRecord> a, List<HelpOfferRowRecord> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _fetchBeaconByIdWithTimeline({
    bool background = false,
    bool afterBlock = false,
    BeaconStatus? statusOverride,
  }) async {
    final generation = ++_contextGeneration;
    final blockGeneration = _blockGeneration;
    bool currentRound() =>
        !isClosed &&
        generation == _contextGeneration &&
        blockGeneration == _blockGeneration;
    try {
      final beaconId = state.beacon.id;
      final myUserId = state.myProfile.id;
      final wasForwardsLoaded = state.forwardsLoaded;
      // Background refreshes (catch-up / invalidation) must not clear loaded
      // context mid-fetch — author HUD CTAs gate on beaconContextLoaded and
      // would flicker off then on. Initial load still clears so room admission
      // waits for enrichment (see beacon_view_initial_load_test).
      final retainLoadedContext = state.beaconContextLoaded;

      late final Beacon beacon;
      try {
        final fetched = await _fetchBeaconByIdOrRetry(beaconId);
        if (!currentRound()) return;
        beacon = _beaconKeepingLocalMembership(
          statusOverride == null
              ? fetched
              : fetched.copyWith(status: statusOverride),
        );
      } on BeaconFetchException catch (error) {
        if (!currentRound()) return;
        // After a block marker a missing Request means the block took the
        // viewer's access away, not a busy read.
        if (!state.beaconContentLoaded ||
            afterBlock ||
            error is BlockedRequestFetchException) {
          emit(
            state.copyWith(
              load: switch (error) {
                BlockedRequestFetchException(:final authorName) =>
                  BeaconViewUnavailable(authorName: authorName),
                _ => BeaconViewLoad.unavailable,
              },
              status: const StateIsSuccess(),
            ),
          );
        } else if (state.retryingContext) {
          emit(
            state.copyWith(
              load: BeaconViewLoad.ready,
              status: StateStatus.isSuccess,
            ),
          );
        } else if (!background) {
          _showSnackError(const BeaconFetchException());
        }
        return;
      }
      if (!currentRound()) return;
      final statusChanged = state.beacon.status != beacon.status;
      if (statusChanged) _closureGeneration++;
      emit(
        state.copyWith(
          beacon: beacon,
          load: retainLoadedContext
              ? BeaconViewLoad.ready
              : BeaconViewLoad.contentRead,
          status: StateStatus.isSuccess,
          closureState: statusChanged ? null : state.closureState,
          closureRead: statusChanged
              ? BeaconContextSlice.unresolved
              : state.closureRead,
        ),
      );
      _markForwardReadOnFirstOpen(beacon);

      // Involvement (offers / Plan activity) stays behind canReadInvolvement.
      // Room participants / room state / Chat-adjacent APIs are member/author only.
      // Null accessLevel (fixtures / local) keeps legacy full-fetch behavior.
      final skipInvolvement = !beacon.canReadInvolvement;
      final isMember = beacon.accessLevel?.isMember ?? true;
      final skipRoom = !isMember;
      final canReadAdmittedHelpers = beacon.canReadAdmittedHelpers;
      // On a background refresh of an already loaded request, a slice that
      // fails (e.g. "Constellation database busy") keeps its current value
      // instead of dropping the whole refresh, so fresh slices such as the
      // room state (next step) still reach the screen.
      Future<_Slice<T>> keepOnError<T>(Future<T> slice) => retainLoadedContext
          ? slice.then<_Slice<T>>(
              (value) => (value: value, kept: false),
              onError: (Object _) => (value: null, kept: true),
            )
          : slice.then<_Slice<T>>((value) => (value: value, kept: false));

      final needsOverviewForwards =
          !skipRoom &&
          !_initialForwardStatusTried &&
          state.needsOverviewForwardStatus;
      var initialForwardStatusLoaded = !needsOverviewForwards;
      var displayStatusLoaded = false;
      var offersResolved = false;
      BeaconDisplayStatusDto? loadedDisplayStatus;
      void emitPrimary(BeaconViewState next) {
        // Only the first load publishes primary slices ahead of the room.
        // Subsequent refreshes keep the existing coherent context snapshot.
        if (!currentRound() || state.firstLoadDone) {
          return;
        }
        emit(
          next.copyWith(
            firstLoadDone:
                offersResolved &&
                displayStatusLoaded &&
                initialForwardStatusLoaded,
          ),
        );
      }

      final offersGeneration = ++_offersGeneration;
      final membershipGeneration = ++_membershipGeneration;
      Future<_OfferRead> loadOffers() async {
        final offers = await _readOffers(beacon, myUserId);
        offersResolved = true;
        if (currentRound() &&
            offersGeneration == _offersGeneration &&
            !state.firstLoadDone) {
          emitPrimary(
            _withOffers(state, beacon, offers, includeTimeline: true),
          );
        }
        return offers;
      }

      Future<BeaconDisplayStatusDto?> loadDisplayStatus() async {
        final displayStatus = await _case.fetchDisplayStatus(
          beaconId,
          checkPendingForwards:
              !wasForwardsLoaded &&
              beacon.status.allowsForward &&
              BeaconViewState.canReadMemberForwards(beacon),
        );
        displayStatusLoaded = true;
        loadedDisplayStatus = displayStatus;
        emitPrimary(state.copyWith(displayStatus: displayStatus));
        return displayStatus;
      }

      // The Overview forwards (and forwards already on screen, on a reload)
      // and the final-check snapshot need only the Request just read, so
      // they leave with this round. Waiting until the round returns re-reads
      // the Request and adds a dependent chain.
      final joinsForwards =
          needsOverviewForwards || (!skipRoom && wasForwardsLoaded);
      final closureGeneration = ++_closureGeneration;
      final closureFuture = _ContextResult.capture(
        _case.fetchClosureStateIfReviewOpenOrClosed(
          beaconId,
          status: beacon.status,
        ),
      );
      final forwardsGeneration = joinsForwards || skipRoom
          ? ++_forwardsGeneration
          : _forwardsGeneration;
      final forwardsFuture = joinsForwards
          ? _ContextResult.capture(
              _readForwards(
                beaconId: beaconId,
                myUserId: myUserId,
                beacon: beacon,
              ),
            )
          : Future<_ContextResult<_ForwardsRead>?>.value();

      // The "Seen by" lookup leaves with the other reads but does not
      // hold the screen back; it lands when it lands.
      final updateReaders = skipRoom
          ? null
          : _case.fetchLatestUpdateReaders(beaconId);
      // Every slice leaves before any is awaited.
      // Without involvement access the viewer still sees their own offer
      // (a declined offerer loses access but must learn why).
      final offersRead = loadOffers();
      final inboxRead = keepOnError(_case.fetchInboxContextForBeacon(beaconId));
      final factCardsRead = _case.fetchFactCards(beaconId);
      final participantsRead = skipRoom
          ? Future<_ContextResult<List<BeaconParticipant>>?>.value()
          : _ContextResult.capture(_case.fetchRoomParticipants(beaconId));
      final roomCueRead = skipRoom
          ? Future<_Slice<BeaconRoomState?>>.value((value: null, kept: false))
          : keepOnError<BeaconRoomState?>(
              retainLoadedContext
                  // A failed room-state fetch must not blank the next step.
                  ? _case.fetchRoomStateOrThrow(beaconId)
                  : _case.fetchRoomStateIfAllowed(beaconId),
            );
      final activityRead = skipRoom || skipInvolvement
          ? Future.value(const <BeaconActivityEvent>[])
          : _case.fetchRoomActivityEvents(beaconId);
      final displayStatusRead = keepOnError(loadDisplayStatus());
      final admittedHelpersRead = canReadAdmittedHelpers
          ? _case.fetchAdmittedHelpers(beaconId)
          : Future.value(const <Profile>[]);
      // Only the showcase (viewer not let in) orders its team strip by
      // acquaintance; members get the HUD and never need it.
      final teamAcquaintanceRead = canReadAdmittedHelpers && skipRoom
          ? _case.fetchTeamAcquaintanceIds(beaconId)
          : Future.value(const <String>{});

      // Future.wait fails with the first slice error to arrive, as that
      // error; the typed read below runs only once every slice succeeded.
      await Future.wait<Object?>([
        offersRead,
        inboxRead,
        factCardsRead,
        participantsRead,
        roomCueRead,
        activityRead,
        displayStatusRead,
        admittedHelpersRead,
        teamAcquaintanceRead,
        closureFuture,
        forwardsFuture,
      ]);
      final offers = await offersRead;
      final (
        inboxSlice,
        factCards,
        membership,
        roomCueSlice,
        roomActivityEvents,
        admittedHelperRoster,
        teamAcquaintanceIds,
        closure,
        forwards,
      ) = await (
        inboxRead,
        factCardsRead,
        participantsRead,
        roomCueRead,
        activityRead,
        admittedHelpersRead,
        teamAcquaintanceRead,
        closureFuture,
        forwardsFuture,
      ).wait;

      final inboxCtx = inboxSlice.kept ? null : inboxSlice.value;
      final roomCueKept = roomCueSlice.kept;
      final beaconRoomCue = roomCueKept
          ? state.beaconRoomCue
          : roomCueSlice.value;
      final openCoordinationBlocker = roomCueKept
          ? state.openCoordinationBlocker
          : beaconRoomCue != null
          ? await _case.fetchOpenCoordinationBlocker(beaconId)
          : null;

      if (!currentRound()) return;
      _hydratePinnedFactsSeen(beaconId, factCards);
      var next = state;
      if (offersGeneration == _offersGeneration) {
        next = _withOffers(next, beacon, offers, includeTimeline: true);
      }
      if (membershipGeneration == _membershipGeneration) {
        next = membership == null
            ? next.copyWith(
                roomParticipants: const [],
                roomParticipantsLoaded: false,
                membershipRead: BeaconContextSlice.unresolved,
              )
            : _withMembership(next, membership);
      }
      if (closureGeneration == _closureGeneration) {
        next = _withClosure(next, closure);
      }
      if (forwardsGeneration == _forwardsGeneration) {
        if (skipRoom) {
          next = _withForwards(next, null);
        } else if (forwards != null) {
          next = _withForwards(next, forwards);
        }
      }
      emit(
        next.copyWith(
          beacon: beacon,
          inboxStatus: inboxCtx == null ? state.inboxStatus : inboxCtx.status,
          forwardProvenance: inboxCtx?.provenance ?? state.forwardProvenance,
          inboxLatestNotePreview:
              inboxCtx?.latestNotePreview ?? state.inboxLatestNotePreview,
          factCards: factCards,
          pinnedFactsSeenAt: _case.pinnedFactsSeenAt(beaconId, myUserId),
          admittedHelperRoster: admittedHelperRoster,
          admittedHelpersLoaded: canReadAdmittedHelpers,
          teamAcquaintanceIds: teamAcquaintanceIds,
          beaconRoomCue: newestRoomState(state.beaconRoomCue, beaconRoomCue),
          openCoordinationBlocker: openCoordinationBlocker,
          roomActivityEvents: roomActivityEvents,
          displayStatus: displayStatusLoaded
              ? loadedDisplayStatus
              : state.displayStatus,
          load: BeaconViewLoad.ready,
          status: StateStatus.isSuccess,
        ),
      );
      if (!background &&
          !retainLoadedContext &&
          offersGeneration == _offersGeneration) {
        if (state.offersLoadError case final error?) {
          _effects.emit(ShowError(error));
        }
      }
      _markLatestUpdateSeen();
      if (updateReaders != null) {
        unawaited(
          _refreshLatestUpdateReaders(beaconId, pending: updateReaders),
        );
      }
      if (needsOverviewForwards) {
        // The read already ran with this round. A failure leaves the status
        // unknown; the screen still finishes loading.
        _initialForwardStatusTried = true;
        initialForwardStatusLoaded = true;
        emitPrimary(state);
      } else if (!_initialForwardStatusTried &&
          state.needsTrailForDirectForward) {
        // A helper card's "forwarded directly" line follows this
        // viewer's trail, which is only known once offers are in hand.
        // Best effort: a failed read leaves the status unknown (no line, no
        // error; the card says "Joined via the network").
        _initialForwardStatusTried = true;
        await _loadForwards(silent: true);
        initialForwardStatusLoaded = true;
        emitPrimary(state);
      }
    } catch (e) {
      if (!currentRound()) return;
      if (!state.beaconContentLoaded) {
        emit(
          state.copyWith(
            load: BeaconViewLoadFailed(e),
            status: const StateIsSuccess(),
          ),
        );
      } else if (state.retryingContext) {
        emit(
          state.copyWith(
            load: BeaconViewLoad.ready,
            status: StateStatus.isSuccess,
          ),
        );
      } else if (!background) {
        _showSnackError(e);
      }
    }
  }

  /// One retry covers session-token refresh races on cold navigation to beacon view.
  Future<Beacon> _fetchBeaconByIdOrRetry(String beaconId) async {
    try {
      return await _case.fetchBeaconById(beaconId);
    } on BlockedRequestFetchException {
      rethrow;
    } on BeaconFetchException {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return _case.fetchBeaconById(beaconId);
    }
  }

  /// Full reload when the initial fetch failed and the screen has no beacon data.
  Future<void> retryInitialLoad() async {
    emit(
      state.copyWith(
        status: const StateIsLoading(),
        load: state.beaconUnavailable
            ? BeaconViewLoad.loading
            : state.contextLoad == BeaconContextLoad.failed
            ? BeaconViewLoad.contentRead
            : state.load,
      ),
    );
    await _fetchBeaconByIdWithTimeline();
  }

  /// The silent initial forward-status read runs at most once per cubit
  /// (success or failure); later content reloads don't re-fire it.
  bool _initialForwardStatusTried = false;

  bool _forwardReadSent = false;

  /// A recipient's first open tells the server they read it, so the
  /// sender's read receipt no longer depends on the involvement read (which
  /// forward recipients are allowed to make, m0280, but the screen loads
  /// lazily). The server stamp is idempotent and scoped to the viewer's own
  /// edge, so it is sent for every forward recipient, whatever their
  /// involvement access. Sent once per open; failure is retried next open.
  void _markForwardReadOnFirstOpen(Beacon beacon) {
    if (_forwardReadSent ||
        !BeaconAccessReason.decode(
          beacon.accessReasons,
        ).contains(BeaconAccessReason.forwarded)) {
      return;
    }
    _forwardReadSent = true;
    unawaited(
      _case
          .markForwardRead(beacon.id)
          .then<void>(
            (_) {},
            onError: (_) {},
          ),
    );
  }

  /// Read People markers without delaying the Request shell or forward trail.
  Future<void> loadForwardPreapprovals({bool silent = true}) async {
    if (isClosed || !state.canReadForwardPreapprovals) return;
    final generation = ++_preapprovalGeneration;
    final blockGeneration = _blockGeneration;
    final trail = state.viewerForwardEdges;
    final result = await _ContextResult.capture(
      _case.fetchForwardPreapprovalGraph(state.beacon.id),
    );
    if (isClosed ||
        generation != _preapprovalGeneration ||
        blockGeneration != _blockGeneration ||
        trail != state.viewerForwardEdges) {
      return;
    }
    switch (result) {
      case _ContextValue<ForwardGraph>(:final value):
        emit(
          state.copyWith(
            forwardPreapprovals: {
              for (final edge in value.edges)
                if (edge.senderId == value.authorId) edge.id: edge,
            },
          ),
        );
      case _ContextError<ForwardGraph>(:final error):
        if (!silent) _showSnackError(error);
    }
  }

  Future<void> revokeForwardPreapproval(String edgeId) async {
    if (!state.isBeaconMine ||
        !state.peopleForwardTrail.any(
          (edge) =>
              edge.id == edgeId &&
              edge.sender.id == state.myProfile.id &&
              edge.canRevokePreapproval,
        )) {
      return;
    }
    try {
      await _case.revokeForwardPreapproval(edgeId);
      // A false result can also mean the approval was already consumed or
      // revoked. Read the current state either way.
      await loadForwardPreapprovals(silent: false);
    } catch (error) {
      if (!isClosed) _showSnackError(error);
    }
  }

  /// Retry the People tab forward trail. Successful reads are cached.
  Future<void> loadForwards() => _loadForwards(silent: false);

  /// Load the count on entry to Overview or People for an admitted member.
  Future<void> prefetchForwards() async {
    if (isClosed || !state.canPrefetchForwards) return;
    await _loadForwards(silent: true);
  }

  /// Forwards opens with the People tab, not on the first expansion gesture.
  Future<void> prefetchPeopleForwards() async {
    if (isClosed || !state.canPrefetchPeopleForwards) return;
    await _loadForwards(silent: true);
  }

  /// [silent] background loads report no error to the user.
  Future<void> _loadForwards({required bool silent}) async {
    final isMember = state.beacon.accessLevel?.isMember ?? true;
    if (!isMember ||
        state.forwardsLoad == ForwardsLoad.loaded ||
        state.forwardsLoading) {
      return;
    }
    final keepLastGood = state.forwardsLoaded;
    final generation = ++_forwardsGeneration;
    final blockGeneration = _blockGeneration;
    emit(
      state.copyWith(
        forwardsLoad: ForwardsLoad.loading,
        forwardsLoadError: null,
      ),
    );
    final result = await _ContextResult.capture(
      _readForwards(
        beaconId: state.beacon.id,
        myUserId: state.myProfile.id,
        beacon: state.beacon,
      ),
    );
    if (isClosed ||
        generation != _forwardsGeneration ||
        blockGeneration != _blockGeneration) {
      return;
    }
    emit(_withForwards(state, result, keepLastGood: keepLastGood));
    if (!silent) {
      if (result case _ContextError<_ForwardsRead>(:final error)) {
        _showSnackError(error);
      }
    }
  }

  BeaconViewState _withForwards(
    BeaconViewState current,
    _ContextResult<_ForwardsRead>? result, {
    bool keepLastGood = false,
  }) {
    if (result case _ContextError<_ForwardsRead>(:final error)) {
      return current.copyWith(
        forwardsLoad: keepLastGood || current.forwardsLoaded
            ? ForwardsLoad.lastGood
            : ForwardsLoad.failed,
        forwardsLoadError: error,
      );
    }
    final value = switch (result) {
      _ContextValue<_ForwardsRead>(:final value) => value,
      _ => null,
    };
    return current.copyWith(
      forwardsLoad: value == null ? ForwardsLoad.idle : ForwardsLoad.loaded,
      forwardsLoadError: null,
      myForwards: value?.myForwards ?? const [],
      viewerForwardEdges: value?.viewerForwardEdges ?? const [],
      pendingPlaceholderForwards: value?.pendingPlaceholderForwards ?? const [],
      forwardReasonSlugs: value?.forwardReasonSlugs ?? const {},
      involvementHelpOfferedIds: value?.involvementHelpOfferedIds ?? const {},
      involvementWatchingIds: value?.involvementWatchingIds ?? const {},
      involvementOnwardForwarderIds:
          value?.involvementOnwardForwarderIds ?? const {},
      involvementRejectedIds: value?.involvementRejectedIds ?? const {},
      hasForwardedThisBeaconOnce: value?.hasForwardedThisBeaconOnce ?? false,
    );
  }

  /// Edges, placeholder sends, involvement and reasons for a loaded beacon.
  /// Involvement uses [beacon] so the read does not fetch the Request again.
  Future<_ForwardsRead> _readForwards({
    required String beaconId,
    required String myUserId,
    required Beacon beacon,
  }) async {
    final edgesRead = _case.fetchForwardEdgesForBeacon(beaconId);
    final involvementRead = _case.fetchInvolvementForBeacon(beacon);
    final detailsRead = _case.fetchForwardTrailDetails(
      beaconId: beaconId,
      includePlaceholders: kPhantomsEnabled && beacon.isRequest,
    );
    // Future.wait fails with the first error to arrive, as that error; the
    // typed read below runs only once every read succeeded.
    await Future.wait<Object?>([edgesRead, involvementRead, detailsRead]);
    final (allEdges, involvement, details) = await (
      edgesRead,
      involvementRead,
      detailsRead,
    ).wait;
    // Live forwards only: a cancelled forward never reached anyone.
    return (
      myForwards: allEdges
          .where((e) => e.sender.id == myUserId && !e.isCancelled)
          .toList(growable: false),
      viewerForwardEdges: viewerForwardTrail(
        allEdges,
        viewerUserId: myUserId,
      ),
      pendingPlaceholderForwards: details.placeholders
          .where(
            (row) => beacon.author.id == myUserId || row.senderId == myUserId,
          )
          .toList(growable: false),
      forwardReasonSlugs: details.reasonsByEdge,
      involvementHelpOfferedIds: involvement.helpOfferedIds,
      involvementWatchingIds: involvement.watchingIds,
      involvementOnwardForwarderIds: involvement.onwardForwarderIds,
      involvementRejectedIds: involvement.rejectedIds,
      // History, not live state: a cancelled forward still counts.
      hasForwardedThisBeaconOnce: allEdges.any((e) => e.sender.id == myUserId),
    );
  }

  Set<String> _visiblePeopleIds() => {
    state.beacon.author.id,
    for (final offer in state.helpOffers) offer.user.id,
    for (final participant in state.roomParticipants) participant.userId,
    for (final helper in state.admittedHelperRoster) helper.id,
    for (final edge in state.viewerForwardEdges) ...{
      edge.sender.id,
      edge.recipient.id,
    },
    for (final edge in state.myForwards) ...{
      edge.sender.id,
      edge.recipient.id,
    },
  }..removeWhere((id) => id.isEmpty);

  static final _zeroDateTime = DateTime.fromMillisecondsSinceEpoch(0);
  static final _emptyBeacon = Beacon(
    createdAt: _zeroDateTime,
    updatedAt: _zeroDateTime,
  );

  static BeaconViewState _idToState(String id, Profile myProfile) =>
      switch (id) {
        _ when id.startsWith('B') => BeaconViewState(
          beacon: _emptyBeacon.copyWith(id: id),
          myProfile: myProfile,
          status: StateStatus.isLoading,
        ),
        _ => BeaconViewState(
          beacon: _emptyBeacon,
          load: BeaconViewLoadFailed('Wrong id: $id'),
        ),
      };
}

/// The viewer's offer as this page shows it, until a refetch differs from
/// [baseline] (the slice from before the write).
final class _OwnOfferOverlay {
  const _OwnOfferOverlay({required this.baseline, required this.row});

  final List<HelpOfferRowRecord> baseline;
  final HelpOfferRowRecord row;
}

/// One help offer row → ordered timeline events (offer / author response / edit / withdraw).
List<TimelineEntry> helpOfferRowsToTimelineEntries({
  required Beacon beacon,
  required HelpOfferRowRecord row,
}) {
  final author = beacon.author;
  final response = CoordinationResponseType.tryFromInt(row.responseType);
  final events = <TimelineEntry>[];

  if (HelpOfferStatus.tryFromInt(row.status) == HelpOfferStatus.inactive) {
    events.add(
      TimelineHelpOfferCreated(
        helpOfferer: row.user,
        message: row.message,
        createdAt: row.createdAt,
        helpType: row.helpType,
      ),
    );
    if (response != null &&
        row.responseUpdatedAt != null &&
        !row.responseUpdatedAt!.isAfter(row.updatedAt)) {
      events.add(
        TimelineAuthorCoordinationResponse(
          author: author,
          helpOfferer: row.user,
          response: response,
          at: row.responseUpdatedAt!,
        ),
      );
    }
    events
      ..add(
        TimelineHelpOfferWithdrawn(
          helpOfferer: row.user,
          message: row.message,
          withdrawnAt: row.updatedAt,
          withdrawReason: row.withdrawReason,
        ),
      )
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return events;
  }

  events.add(
    TimelineHelpOfferCreated(
      helpOfferer: row.user,
      message: row.message,
      createdAt: row.createdAt,
      helpType: row.helpType,
    ),
  );
  if (response != null && row.responseUpdatedAt != null) {
    events.add(
      TimelineAuthorCoordinationResponse(
        author: author,
        helpOfferer: row.user,
        response: response,
        at: row.responseUpdatedAt!,
      ),
    );
  }
  // The helper's own edit only, not the accept/admission writes.
  final editedAt = row.editedAt;
  if (editedAt != null) {
    events.add(
      TimelineHelpOfferUpdated(
        helpOfferer: row.user,
        message: row.message,
        updatedAt: editedAt,
        helpType: row.helpType,
      ),
    );
  }
  events.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  return events;
}
