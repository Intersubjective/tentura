import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/pending_help_offer.dart';
import 'package:tentura/features/my_work/domain/group_my_work_obligations.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon_plan/domain/entity/plan_viewer_slice.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';

import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/domain/port/my_work_sort_preference_port.dart';
import 'package:tentura/features/my_work/domain/use_case/my_work_case.dart';
import 'package:tentura/ui/bloc/reload_when_online.dart';

import 'my_work_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'my_work_state.dart';

class MyWorkCubit extends Cubit<MyWorkState> {
  MyWorkCubit({
    required this._userId,
    MyWorkCase? myWorkCase,
    RealtimeSyncCase? realtimeSyncCase,
    BlockCase? blockCase,
    MyWorkSortPreferencePort? sortPreference,
  }) : _myWorkCase = myWorkCase ?? GetIt.I<MyWorkCase>(),
       _sortPreference =
           sortPreference ??
           (GetIt.I.isRegistered<MyWorkSortPreferencePort>()
               ? GetIt.I<MyWorkSortPreferencePort>()
               : null),
       super(const MyWorkState()) {
    _hidden = hides?.requestIds ?? const {};
    _hideChanges = hides?.changes.listen((_) => _onHidesChanged());
    unawaited(_restoreSort());
    _beaconChanges = _myWorkCase.beaconChanges.listen(
      _onBeaconChanged,
      cancelOnError: false,
    );
    _helpOfferChanges = _myWorkCase.helpOfferChanges.listen(
      (_) => _scheduleHintRefresh(),
      cancelOnError: false,
    );
    _forwardChanges = _myWorkCase.forwardChanges.listen(
      (_) => _scheduleHintRefresh(),
      cancelOnError: false,
    );
    _readWatermarkSub = _myWorkCase.readWatermarkChanges.listen(
      _onReadWatermarkChanged,
      cancelOnError: false,
    );
    _deskRelevantChanges = _myWorkCase.deskRelevantInvalidations.listen(
      _onDeskRelevantInvalidation,
      cancelOnError: false,
    );
    // U13c published these for projection owners and had none. My Desk is
    // one: a Request that changes surface or gains state has to be re-read
    // here, or the desk keeps showing work that is no longer the viewer's.
    _requestInvalidations = _myWorkCase.requestInvalidations.listen(
      _onRequestInvalidated,
      cancelOnError: false,
    );
    // A plan write anywhere (a tick, a revision, «Понятно») changes the
    // plan rows of that Request's card (#220 §5.8).
    _planChanges = _myWorkCase.planChanges.listen(
      _onRequestInvalidated,
      cancelOnError: false,
    );
    _bookkeepingRefresh = _myWorkCase.bookkeepingRefresh.listen(
      (_) => _scheduleHintRefresh(),
      cancelOnError: false,
    );
    _catchUps = _myWorkCase.catchUps.listen(
      (_) => _scheduleHintRefresh(),
      cancelOnError: false,
    );
    final realtime =
        realtimeSyncCase ??
        (GetIt.I.isRegistered<RealtimeSyncCase>()
            ? GetIt.I<RealtimeSyncCase>()
            : null);
    if (realtime != null) {
      _obligationNotificationChanges = realtime
          .changesFor(const {RealtimeEntityKind.notification})
          .listen(
            (_) => _scheduleHintRefresh(),
            cancelOnError: false,
          );
    }
    final block =
        blockCase ??
        (GetIt.I.isRegistered<BlockCase>() ? GetIt.I<BlockCase>() : null);
    if (block != null) {
      _blockChanges = block.changes.listen(
        (_) => _scheduleHintRefresh(),
        cancelOnError: false,
      );
    }
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () =>
          state.loadError != null || state.refreshError != null,
      reload: () => unawaited(fetch()),
    );
    unawaited(fetch());
  }

  static const _pendingRetryDelay = Duration(milliseconds: 400);

  final String _userId;
  StreamSubscription<void>? _hideChanges;
  late Set<String> _hidden;
  ConstellationFieldHideCase? get hides => _myWorkCase.hides;

  bool canHide(Beacon beacon) =>
      hides != null &&
      beacon.author.id != _userId &&
      beacon.accessReasons & BeaconAccessReason.admitted.bit == 0;

  void _onHidesChanged() {
    final next = hides!.requestIds;
    if (isClosed || setEquals(_hidden, next)) return;
    _hidden = next;
    _pendingDeskBeaconIds.removeAll(next);
    // Invalidate both in-flight loads, even when archived data isn't mounted.
    ++_fetchSeq;
    emit(
      state.copyWith(
        nonArchivedCards: state.nonArchivedCards
            .where((c) => !next.contains(c.beaconId))
            .toList(),
        archivedCards: state.archivedCards
            .where((c) => !next.contains(c.beaconId))
            .toList(),
        attentionByBeacon: {...state.attentionByBeacon}
          ..removeWhere((id, _) => next.contains(id)),
      ),
    );
    unawaited(fetch(showLoading: false));
  }

  final MyWorkCase _myWorkCase;

  /// The order saved on this device (#431); null = no persistence.
  final MyWorkSortPreferencePort? _sortPreference;

  /// Incremented on every user [setSort]; a saved order read after the user
  /// already chose one must not overwrite that choice.
  int _sortEpoch = 0;

  /// Incremented on every [fetch]; stale async completions must not emit.
  int _fetchSeq = 0;

  /// Authored desk cards from repository events not yet confirmed by desk init.
  final _pendingDeskBeaconIds = <String>{};

  Timer? _pendingRetryTimer;
  Timer? _busyRefreshRetry;
  late final _hintRefreshRequests = BurstCoalescer<void>((_) {
    if (!isClosed && _busyRefreshRetry == null) {
      unawaited(fetch(showLoading: false));
    }
  });

  bool _fetchInFlight = false;
  bool _fetchQueued = false;
  Completer<void>? _queuedFetchCompletion;
  int _decisionEpoch = 0;

  /// Bumped on every optional clear; orders clears against desk-wide reads.
  int _clearEpoch = 0;

  /// Optional updates the user cleared, by receipt id, while a desk-wide
  /// attention read might still be outstanding. A read that started before
  /// the clear answers with the projection as it was then, so it must not
  /// bring the row back.
  final _recentClears = <String, ({int epoch, String beaconId})>{};

  int _attentionReadsInFlight = 0;

  late final StreamSubscription<RepositoryEvent<Beacon>> _beaconChanges;

  late final StreamSubscription<dynamic> _helpOfferChanges;

  late final StreamSubscription<String> _forwardChanges;

  late final StreamSubscription<String> _readWatermarkSub;

  late final StreamSubscription<BeaconRoomInvalidation> _deskRelevantChanges;

  late final StreamSubscription<String> _requestInvalidations;
  late final StreamSubscription<String> _planChanges;
  late final StreamSubscription<void> _bookkeepingRefresh;
  late final StreamSubscription<void> _catchUps;
  StreamSubscription<RealtimeEntityChange>? _obligationNotificationChanges;
  StreamSubscription<dynamic>? _blockChanges;
  late final ReloadWhenOnline _reloadWhenOnline;

  @override
  Future<void> close() async {
    await _hideChanges?.cancel();
    _busyRefreshRetry?.cancel();
    _pendingRetryTimer?.cancel();
    await _reloadWhenOnline.close();
    _hintRefreshRequests.dispose();
    await _beaconChanges.cancel();
    await _helpOfferChanges.cancel();
    await _forwardChanges.cancel();
    await _readWatermarkSub.cancel();
    await _deskRelevantChanges.cancel();
    await _requestInvalidations.cancel();
    await _planChanges.cancel();
    await _bookkeepingRefresh.cancel();
    await _catchUps.cancel();
    await _obligationNotificationChanges?.cancel();
    await _blockChanges?.cancel();
    return super.close();
  }

  /// All hint sources describe the same desk projection. Wait for the burst
  /// (including AttentionCase's later announcement) before reading it once.
  void _scheduleHintRefresh() {
    if (isClosed) return;
    _decisionEpoch++;
    if (state.firstLoadDone && !state.refreshingDecisions) {
      emit(state.copyWith(refreshingDecisions: true));
    }
    if (_fetchInFlight) {
      _fetchQueued = true;
    } else if (_busyRefreshRetry == null) {
      _hintRefreshRequests.request(null);
    }
  }

  /// A read (in this or another session of the reader) only moves the card's
  /// unread: recompute it from the loaded card, never re-read the desk.
  void _onReadWatermarkChanged(String beaconId) {
    if (isClosed) return;
    var changed = false;
    List<MyWorkCardViewModel> resolve(List<MyWorkCardViewModel> cards) => [
      for (final card in cards)
        if (card.beaconId == beaconId)
          () {
            final resolved = _myWorkCase.resolveRoomUnread(card);
            changed |= !identical(resolved, card);
            return resolved;
          }()
        else
          card,
    ];
    final nonArchived = resolve(state.nonArchivedCards);
    final archived = resolve(state.archivedCards);
    if (!changed) return;
    emit(
      state.copyWith(nonArchivedCards: nonArchived, archivedCards: archived),
    );
  }

  void _onRequestInvalidated(String beaconId) {
    if (beaconId.isEmpty) return;
    _scheduleHintRefresh();
  }

  void _onDeskRelevantInvalidation(BeaconRoomInvalidation invalidation) =>
      _onRequestInvalidated(invalidation.beaconId);

  Future<void> fetch({bool showLoading = true}) async {
    if (_fetchInFlight) {
      _fetchQueued = true;
      _decisionEpoch++;
      await (_queuedFetchCompletion ??= Completer<void>()).future;
      return;
    }
    await _runFetch(showLoading: showLoading);
  }

  Future<void> _runFetch({required bool showLoading}) async {
    _busyRefreshRetry?.cancel();
    _busyRefreshRetry = null;
    _fetchInFlight = true;
    _fetchQueued = false;
    try {
      final seq = ++_fetchSeq;
      final decisionEpoch = _decisionEpoch;
      final filterBefore = state.filter;
      final firstLoad = !state.firstLoadDone;
      if (firstLoad && showLoading) {
        emit(
          state.copyWith(
            status: StateStatus.isLoading,
            archivedFetchInProgress: false,
            deskInitLoaded: false,
            nonArchivedProjectionLoaded: false,
          ),
        );
      }
      if (!firstLoad) {
        emit(state.copyWith(refreshingDecisions: true, refreshError: null));
      }
      ({List<MyWorkCardViewModel> cards, int archivedCountHint})? initialCards;
      try {
        final init = await _myWorkCase.loadDeskInit(userId: _userId);
        if (isClosed || seq != _fetchSeq) {
          return;
        }
        emit(state.copyWith(deskInitLoaded: true));
        final withClosureStates = await _myWorkCase.loadClosureStates(
          init.nonArchivedCards,
        );
        if (isClosed || seq != _fetchSeq) {
          return;
        }
        final merged = mergeMyWorkDeskCards(
          serverCards: withClosureStates,
          localCards: state.nonArchivedCards,
          preferIds: _pendingDeskBeaconIds,
        );
        if (firstLoad) {
          initialCards = (
            cards: merged,
            archivedCountHint: init.archivedCountHint,
          );
        }
        final mergedIds = merged.map((c) => c.beaconId).toSet();
        final stillPending = _pendingDeskBeaconIds.difference(mergedIds);
        // A local card kept over a stale server row stays pending, so a later
        // stale read cannot revert it.
        final keptOverServer = {
          for (final c in merged)
            if (withClosureStates.any((s) => s.beaconId == c.beaconId) &&
                !withClosureStates.any((s) => identical(s, c)))
              c.beaconId,
        };
        final startEpoch = _clearEpoch;
        _attentionReadsInFlight++;
        final Map<String, MyWorkBeaconAttention> read;
        try {
          read = await _myWorkCase.loadMyWorkAttention(mergedIds);
          if (isClosed || seq != _fetchSeq || decisionEpoch != _decisionEpoch) {
            return;
          }
          final attention = _keepClearsMadeSince(startEpoch, read);
          _pendingDeskBeaconIds.removeWhere(
            (id) => mergedIds.contains(id) && !keptOverServer.contains(id),
          );
          emit(
            state.copyWith(
              status: const StateIsSuccess(),
              loadError: null,
              refreshError: null,
              refreshingDecisions: false,
              nonArchivedProjectionLoaded: true,
              nonArchivedCards: merged,
              archivedCountHint: init.archivedCountHint,
              archivedCards: const [],
              archivedDataFetched: false,
              attentionByBeacon: {
                for (final card in merged)
                  if (attention[card.beaconId] case final entry?)
                    card.beaconId: entry.copyWith(
                      liveObligations: [
                        for (final receipt in entry.liveObligations)
                          if (_keepDecisionReceipt(card.beacon, receipt))
                            receipt,
                      ],
                    ),
              },
              attentionLoaded: true,
              firstLoadDone: true,
            ),
          );
        } finally {
          if (--_attentionReadsInFlight == 0) _recentClears.clear();
        }
        _schedulePendingRetryIfNeeded(stillPending);
        if (filterBefore == MyWorkFilter.archived) {
          emit(state.copyWith(archivedFetchInProgress: true));
          unawaited(_loadArchived(seq));
        }
      } catch (e) {
        if (isClosed || seq != _fetchSeq || decisionEpoch != _decisionEpoch) {
          return;
        }
        if (!firstLoad &&
            !showLoading &&
            e is RemoteApiRetryLaterException &&
            e.retryAfter > Duration.zero) {
          // Admission rejected the read, not the invalidation. Keep the
          // projection dirty (and its decisions unavailable) until a fresh
          // snapshot lands. Later hints share the pending refresh.
          final delay = e.retryAfter > BurstCoalescer.window
              ? e.retryAfter
              : BurstCoalescer.window;
          _busyRefreshRetry = Timer(delay, () {
            _busyRefreshRetry = null;
            if (!isClosed) unawaited(fetch(showLoading: false));
          });
          return;
        }
        final retainedCards =
            state.nonArchivedCards.isNotEmpty || state.archivedCards.isNotEmpty;
        if ((firstLoad || !retainedCards) &&
            _shouldShowFullScreenLoadError(showLoading: showLoading)) {
          emit(
            state.copyWith(
              loadError: e,
              // A failed initial attention read keeps the Request rows in
              // hand, but not a ready decision projection.
              nonArchivedCards: initialCards?.cards ?? state.nonArchivedCards,
              archivedCountHint:
                  initialCards?.archivedCountHint ?? state.archivedCountHint,
              nonArchivedProjectionLoaded:
                  initialCards != null || state.nonArchivedProjectionLoaded,
              refreshingDecisions: false,
              status: const StateIsSuccess(),
            ),
          );
        } else {
          emit(state.copyWith(refreshError: e, refreshingDecisions: false));
        }
      }
    } finally {
      _fetchInFlight = false;
      final queuedCompletion = _queuedFetchCompletion;
      _queuedFetchCompletion = null;
      try {
        if (_fetchQueued && !isClosed) {
          // A hint may have invalidated this response without an explicit
          // waiter. Still finish the replacement read before fetch returns.
          await _runFetch(showLoading: false);
        }
      } finally {
        queuedCompletion?.complete();
      }
    }
  }

  Future<void> withdrawOffer({
    required String beaconId,
    required String message,
    required String reason,
  }) async {
    await _myWorkCase.withdrawOffer(
      beaconId: beaconId,
      message: message,
      reason: reason,
    );
  }

  Future<void> archiveBeacon(String beaconId) async {
    final cardIndex = state.nonArchivedCards.indexWhere(
      (c) => c.beaconId == beaconId,
    );
    final card = cardIndex >= 0 ? state.nonArchivedCards[cardIndex] : null;
    if (card != null && card.viewerArchived) {
      return;
    }

    await _myWorkCase.archiveBeacon(beaconId: beaconId, userId: _userId);
    _pendingDeskBeaconIds.remove(beaconId);

    final updated = card == null
        ? null
        : myWorkCardAfterArchiveRevocation(card);
    if (updated == null) {
      _removeBeaconFromState(beaconId);
    } else if (cardIndex >= 0) {
      final nextCards = List<MyWorkCardViewModel>.from(state.nonArchivedCards);
      nextCards[cardIndex] = updated;
      emit(state.copyWith(nonArchivedCards: nextCards));
    }

    emit(
      state.copyWith(
        archivedCountHint: state.archivedCountHint + 1,
        archivedDataFetched: false,
      ),
    );
  }

  Future<void> unarchiveBeacon(String beaconId) async {
    await _myWorkCase.unarchiveBeacon(beaconId: beaconId, userId: _userId);
    emit(
      state.copyWith(
        archivedCards: state.archivedCards
            .where((c) => c.beaconId != beaconId)
            .toList(),
        archivedCountHint: state.archivedCountHint > 0
            ? state.archivedCountHint - 1
            : 0,
      ),
    );
    unawaited(fetch());
  }

  void setFilter(MyWorkFilter filter) {
    if (filter == MyWorkFilter.archived &&
        !state.archivedDataFetched &&
        !state.archivedFetchInProgress) {
      emit(state.copyWith(filter: filter, archivedFetchInProgress: true));
      unawaited(_loadArchived(_fetchSeq));
      return;
    }
    emit(state.copyWith(filter: filter));
  }

  void setSort(MyWorkSort sort) {
    if (state.sort == sort) return;
    _sortEpoch++;
    emit(state.copyWith(sort: sort));
    unawaited(_saveSort(sort));
  }

  Future<void> _saveSort(MyWorkSort sort) async {
    try {
      await _sortPreference?.setSort(sort);
    } catch (_) {
      // Best effort: the order still applies for this session.
    }
  }

  /// Restores the order saved on this device without writing it back.
  Future<void> _restoreSort() async {
    final preference = _sortPreference;
    if (preference == null) return;
    final epoch = _sortEpoch;
    MyWorkSort? saved;
    try {
      saved = await preference.getSort();
    } catch (_) {
      return;
    }
    if (isClosed || saved == null || epoch != _sortEpoch) return;
    if (saved == state.sort) return;
    emit(state.copyWith(sort: saved));
  }

  Future<void> _loadArchived(int seq) async {
    try {
      final archived = await _myWorkCase.loadDeskArchived(userId: _userId);
      if (isClosed || seq != _fetchSeq) {
        return;
      }
      final activeHelpIds = {
        for (final card in state.nonArchivedCards)
          if (!card.viewerArchived &&
              card.sources.contains(MyWorkMembershipSource.helpOffered))
            card.beaconId,
      };
      emit(
        state.copyWith(
          archivedFetchInProgress: false,
          archivedDataFetched: true,
          // An offer can return to the desk while an archive read still
          // contains the older membership. A current helper row wins.
          archivedCards: [
            for (final card in archived.archivedCards)
              if (!activeHelpIds.contains(card.beaconId)) card,
          ],
          loadError: null,
          status: const StateIsSuccess(),
        ),
      );
      await _loadArchivedAttention(seq);
    } catch (e) {
      if (isClosed || seq != _fetchSeq) {
        return;
      }
      emit(
        state.copyWith(
          archivedFetchInProgress: false,
          loadError: _shouldShowArchivedLoadError() ? e : null,
          status: const StateIsSuccess(),
        ),
      );
    }
  }

  bool _keepDecisionReceipt(Beacon beacon, AttentionReceipt receipt) {
    if (receipt.presentationKey != 'help_offer_submitted') return true;
    final offers = beacon.helpOfferDecisions;
    if (offers == null) return true;
    final offer = offers[myWorkObligationOffererId(receipt)];
    return offer != null &&
        isActionablePendingOffer(
          status: beacon.status,
          viewerCanAct: beacon.author.id == _userId,
          offer: offer,
          hasPendingBackupDecision: true,
        );
  }

  void _onBeaconChanged(RepositoryEvent<Beacon> event) => switch (event) {
    RepositoryEventCreate<Beacon>(value: final b) ||
    RepositoryEventUpdate<Beacon>(
      value: final b,
    ) => _onAuthoredBeaconChanged(b),
    RepositoryEventInvalidate<Beacon>() => _scheduleHintRefresh(),
    RepositoryEventDelete<Beacon>(value: final b) => _onBeaconDeleted(b.id),
    _ => null,
  };

  void _onAuthoredBeaconChanged(Beacon beacon) {
    if (beacon.id.isEmpty || beacon.author.id != _userId) {
      unawaited(fetch(showLoading: false));
      return;
    }
    _pendingDeskBeaconIds.add(beacon.id);
    emit(
      state.copyWith(
        status: const StateIsSuccess(),
        nonArchivedCards: upsertAuthoredMyWorkCard(
          state.nonArchivedCards,
          beacon,
        ),
      ),
    );
    unawaited(fetch(showLoading: false));
  }

  void _onBeaconDeleted(String beaconId) {
    _pendingDeskBeaconIds.remove(beaconId);
    _removeBeaconFromState(beaconId);
  }

  void _schedulePendingRetryIfNeeded(Set<String> stillPending) {
    _pendingRetryTimer?.cancel();
    if (stillPending.isEmpty || isClosed) {
      return;
    }
    final retryIds = Set<String>.from(stillPending);
    _pendingRetryTimer = Timer(_pendingRetryDelay, () {
      if (isClosed) {
        return;
      }
      unawaited(_retryPendingDesk(retryIds));
    });
  }

  Future<void> _retryPendingDesk(Set<String> retryIds) async {
    await fetch(showLoading: false);
    _pendingDeskBeaconIds.removeAll(retryIds);
  }

  void _removeBeaconFromState(String beaconId) {
    emit(
      state.copyWith(
        nonArchivedCards: state.nonArchivedCards
            .where((c) => c.beaconId != beaconId)
            .toList(),
        archivedCards: state.archivedCards
            .where((c) => c.beaconId != beaconId)
            .toList(),
      ),
    );
  }

  bool _shouldShowFullScreenLoadError({required bool showLoading}) {
    if (showLoading) {
      return true;
    }
    return state.nonArchivedCards.isEmpty &&
        (state.filter != MyWorkFilter.archived || state.archivedCards.isEmpty);
  }

  bool _shouldShowArchivedLoadError() =>
      state.filter == MyWorkFilter.archived && state.archivedCards.isEmpty;

  /// Clears one **optional** event off a Request (the × on a mini-card).
  ///
  /// An obligation has no such route: U07b removed generic settlement and the
  /// server refuses it, so this drops the receipt from the optional projection
  /// only and leaves every live obligation alone (D04, §5).
  Future<void> clearOptionalEvent(String beaconId, String receiptId) async {
    if (beaconId.isEmpty || receiptId.isEmpty) return;
    final current = state.attentionByBeacon[beaconId];
    if (current != null &&
        current.liveObligations.any((r) => r.id == receiptId)) {
      return;
    }
    // R6 — kept so the removal stays reversible. Everything below has to be
    // able to put this row back: a refusal is an answer, not a delay.
    final previous = current;
    _recentClears[receiptId] = (epoch: ++_clearEpoch, beaconId: beaconId);
    if (current != null) {
      emit(
        state.copyWith(
          attentionByBeacon: {
            ...state.attentionByBeacon,
            beaconId: current.copyWith(
              unseenCount: current.unseenCount > 0
                  ? current.unseenCount - 1
                  : 0,
              latestUnseen: current.latestUnseen?.id == receiptId
                  ? null
                  : current.latestUnseen,
            ),
          },
        ),
      );
    }
    final AttentionClearResult result;
    try {
      result = await _myWorkCase.clearReceipt(receiptId);
    } catch (_) {
      _recentClears.remove(receiptId);
      _restoreAttention(beaconId, previous);
      await fetch(showLoading: false);
      rethrow;
    }
    if (isClosed) return;
    if (!result.appliedReceiptIds.contains(receiptId)) {
      // `skipped`, `denied`, `stale` — or simply a receipt the server did
      // not touch. None of them is a clear.
      _recentClears.remove(receiptId);
      _restoreAttention(beaconId, previous);
      return;
    }
    // Applied. The client holds one preview, not the list, so it cannot know
    // what the card shows next — only the server can say. Re-read this one
    // Request and adopt the answer whole, rather than leaving a card that
    // has a total and nothing to render (the derivation zeroes exactly that).
    await _adoptServerAttention(beaconId, fallback: previous);
  }

  /// Closes the card of a help-offer obligation that cannot be answered any
  /// more. The server settles each of [receiptIds] (every live receipt of the
  /// helper), and the row leaves in one update; the card then adopts its answer.
  /// Every receipt is attempted; the dismissed ones leave the row even when
  /// another is refused, and the first refusal is rethrown after the row is
  /// updated, for the caller to say why.
  Future<void> dismissObligation(
    String beaconId,
    Iterable<String> receiptIds,
  ) async {
    final ids = receiptIds.where((id) => id.isNotEmpty).toSet();
    if (beaconId.isEmpty || ids.isEmpty) return;
    final settled = <String>{};
    Object? refusal;
    StackTrace? refusalTrace;
    for (final id in ids) {
      try {
        await _myWorkCase.dismissObligation(id);
        settled.add(id);
      } catch (e, st) {
        refusal ??= e;
        refusalTrace ??= st;
      }
    }
    if (isClosed) return;
    // Settled: those rows go now, whatever the re-read below manages to say.
    final current = state.attentionByBeacon[beaconId];
    if (current != null) {
      emit(
        state.copyWith(
          attentionByBeacon: {
            ...state.attentionByBeacon,
            beaconId: current.copyWith(
              liveObligations: [
                for (final r in current.liveObligations)
                  if (!settled.contains(r.id)) r,
              ],
            ),
          },
        ),
      );
    }
    await _adoptServerAttention(beaconId, fallback: current);
    if (refusal != null) {
      Error.throwWithStackTrace(refusal, refusalTrace!);
    }
  }

  /// «Готово» on a plan step row of a card (#220 §5.8). The step leaves the
  /// card at once; a refusal restores it and rethrows for the row to say
  /// why.
  Future<void> planStepDone(String beaconId, String stepId) async {
    if (beaconId.isEmpty || stepId.isEmpty) return;
    final previous = _planSliceOf(beaconId);
    _replacePlanSlice(beaconId, previous?.withoutStep(stepId));
    try {
      await _myWorkCase.planStepDone(stepId);
    } catch (_) {
      _replacePlanSlice(beaconId, previous);
      rethrow;
    } finally {
      if (!isClosed) unawaited(fetch(showLoading: false));
    }
  }

  /// «Понятно» on the plan changes row of a card (#220 §5.8).
  Future<void> planAck(String beaconId, int uptoSeq) async {
    if (beaconId.isEmpty) return;
    final previous = _planSliceOf(beaconId);
    _replacePlanSlice(beaconId, previous?.withoutPending());
    try {
      await _myWorkCase.planAck(beaconId: beaconId, uptoSeq: uptoSeq);
    } catch (_) {
      _replacePlanSlice(beaconId, previous);
      rethrow;
    } finally {
      if (!isClosed) unawaited(fetch(showLoading: false));
    }
  }

  PlanViewerSlice? _planSliceOf(String beaconId) {
    for (final c in state.nonArchivedCards) {
      if (c.beaconId == beaconId) return c.planSlice;
    }
    return null;
  }

  void _replacePlanSlice(String beaconId, PlanViewerSlice? slice) {
    if (isClosed || slice == null) return;
    emit(
      state.copyWith(
        nonArchivedCards: [
          for (final c in state.nonArchivedCards)
            if (c.beaconId == beaconId) c.copyWith(planSlice: slice) else c,
        ],
      ),
    );
  }

  void _restoreAttention(String beaconId, MyWorkBeaconAttention? previous) {
    if (isClosed || previous == null) return;
    emit(
      state.copyWith(
        attentionByBeacon: {
          ...state.attentionByBeacon,
          beaconId: previous,
        },
      ),
    );
  }

  Future<void> _adoptServerAttention(
    String beaconId, {
    required MyWorkBeaconAttention? fallback,
  }) async {
    final Map<String, MyWorkBeaconAttention> fresh;
    try {
      fresh = await _myWorkCase.loadMyWorkAttention({beaconId});
    } catch (_) {
      // The clear did land; only the re-read failed. Leave the optimistic
      // projection in place and let the next refresh reconcile it.
      return;
    }
    if (isClosed) return;
    final row = fresh[beaconId];
    if (row == null) return;
    emit(
      state.copyWith(
        attentionByBeacon: {
          ...state.attentionByBeacon,
          beaconId: row,
        },
      ),
    );
  }

  /// Optimistically zeroes the card's unseen badge as the Request opens.
  ///
  /// It does **not** mark anything read: §4's open gesture is a *clear*, and
  /// the detail host applies it once the Request has displayed. Marking read
  /// here was the read axis standing in for the clear axis (D02), and it also
  /// fired before navigation, so a forbidden open still burned the badge.
  Future<void> openedBeacon(String beaconId) async {
    if (beaconId.isEmpty) return;
    final current = state.attentionByBeacon[beaconId];
    if (current != null && current.unseenCount > 0) {
      emit(
        state.copyWith(
          attentionByBeacon: {
            ...state.attentionByBeacon,
            beaconId: current.copyWith(unseenCount: 0),
          },
        ),
      );
    }
  }

  Future<void> _loadArchivedAttention(int seq) async {
    final ids = {for (final card in state.archivedCards) card.beaconId};
    if (ids.isEmpty) return;
    final startEpoch = _clearEpoch;
    _attentionReadsInFlight++;
    try {
      final read = await _myWorkCase.loadMyWorkAttention(ids);
      if (isClosed || seq != _fetchSeq) return;
      emit(
        state.copyWith(
          attentionByBeacon: {
            for (final entry in state.attentionByBeacon.entries)
              if (!ids.contains(entry.key)) entry.key: entry.value,
            ..._keepClearsMadeSince(startEpoch, read),
          },
        ),
      );
    } finally {
      if (--_attentionReadsInFlight == 0) _recentClears.clear();
    }
  }

  /// For a Request whose update was cleared after the read began, the read's
  /// preview is older than the user's gesture: keep the current preview
  /// (optimistic, or the server's own answer to the clear) over it.
  Map<String, MyWorkBeaconAttention> _keepClearsMadeSince(
    int startEpoch,
    Map<String, MyWorkBeaconAttention> read,
  ) {
    final clearedSince = {
      for (final c in _recentClears.values)
        if (c.epoch > startEpoch) c.beaconId,
    };
    if (clearedSince.isEmpty) return read;
    return {
      for (final e in read.entries)
        e.key: switch (state.attentionByBeacon[e.key]) {
          final current? when clearedSince.contains(e.key) => e.value.copyWith(
            unseenCount: current.unseenCount,
            latestUnseen: current.latestUnseen,
          ),
          _ => e.value,
        },
    };
  }
}
