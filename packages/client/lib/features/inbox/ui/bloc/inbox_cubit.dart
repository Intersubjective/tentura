import 'dart:async';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/entity/inbox_item.dart';
import '../../domain/use_case/inbox_case.dart';
import '../../domain/enum.dart';
import '../message/inbox_messages.dart';
import 'inbox_state.dart';
import 'inbox_operational_cubit.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'inbox_state.dart';

class InboxCubit extends Cubit<InboxState> {
  InboxCubit({
    required String userId,
    InboxCase? inboxCase,
    InboxOperationalCubit? operationalCubit,
    PostMembershipRepository? postMembershipRepository,
    UiEffectPort? effects,
  }) : _userId = userId,
       _postMembershipRepository = postMembershipRepository,
       _inboxCase = inboxCase ?? GetIt.I<InboxCase>(),
       _operationalCubit =
           operationalCubit ??
           (GetIt.I.isRegistered<InboxOperationalCubit>()
               ? GetIt.I<InboxOperationalCubit>()
               : null),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(
         InboxState(
           currentUserId: userId,
           status: StateStatus.isLoading,
         ),
       ) {
    _helpOfferChanges = _inboxCase.helpOfferChanges.listen(
      _onHelpOfferChanged,
      cancelOnError: false,
    );
    _forwardCommandCompleted = _inboxCase.forwardCommandCompleted.listen(
      _fetchAndNotifyIfMoved,
      cancelOnError: false,
    );
    _inboxLocalMutations = _inboxCase.localMutations.listen(
      (_) {
        _forceNextInboxRead = true;
        unawaited(fetch(showLoading: false, showError: false));
      },
      cancelOnError: false,
    );
    _readWatermarkChanges = _inboxCase.readWatermarkChanges.listen(
      _onReadWatermarkChanged,
      cancelOnError: false,
    );
    _deskRelevantChanges = _inboxCase.deskRelevantChanges.listen(
      _onDeskRelevantChanged,
      cancelOnError: false,
    );
    _catchUps = _inboxCase.catchUps.listen(
      (_) => _deskRelevantRequests.request(null),
      cancelOnError: false,
    );
    unawaited(fetch());
  }

  final String _userId;
  final InboxCase _inboxCase;
  final InboxOperationalCubit? _operationalCubit;

  // Built from DI on first use: only returning a Post needs it.
  PostMembershipRepository? _postMembershipRepository;

  final UiEffectPort _effects;

  late final _deskRelevantRequests = BurstCoalescer<void>((_) {
    if (!isClosed) {
      unawaited(
        _fetch(
          showLoading: false,
          showError: false,
          shareRefresh: true,
        ),
      );
    }
  });

  late final StreamSubscription<HelpOfferEvent> _helpOfferChanges;
  late final StreamSubscription<String> _forwardCommandCompleted;
  late final StreamSubscription<void> _inboxLocalMutations;
  late final StreamSubscription<String> _readWatermarkChanges;
  late final StreamSubscription<String> _deskRelevantChanges;
  late final StreamSubscription<void> _catchUps;

  /// Single-flight gate so overlapping catch-up/local refreshes cannot discard
  /// an in-flight initial load and leave [StateIsLoading] stuck.
  Completer<bool>? _fetchGate;
  var _fetchQueued = false;
  var _queuedShareRefresh = false;
  var _forceNextInboxRead = false;

  void _emitSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  void _onHelpOfferChanged(HelpOfferEvent event) => switch (event) {
    HelpOfferCreated(:final beaconId) => _removeInboxItem(beaconId),
    HelpOfferWithdrawn() || HelpOfferInvalidated() => _onDeskRelevantChanged(
      event.beaconId,
    ),
  };

  void _removeInboxItem(String beaconId) {
    if (isClosed) return;
    emit(
      state.copyWith(
        items: state.items.where((e) => e.beaconId != beaconId).toList(),
        status: const StateIsSuccess(),
      ),
    );
    _reportInboxActivity();
  }

  void _reportInboxActivity() {
    _operationalCubit?.report(
      needsMeCount: state.needsMe.length,
      loadComplete: state.isSuccess && state.projectionLoaded,
    );
  }

  void _onDeskRelevantChanged(String beaconId) {
    if (isClosed || beaconId.isEmpty) return;
    _deskRelevantRequests.request(null);
  }

  Future<void> _fetchAndNotifyIfMoved(String beaconId) async {
    if (isClosed) return;
    final previousIdx = state.items.indexWhere((e) => e.beaconId == beaconId);
    final previousStatus = previousIdx >= 0
        ? state.items[previousIdx].status
        : null;

    final ok = await fetch(showLoading: false, showError: false);

    if (isClosed || !ok) return;

    final newIdx = state.items.indexWhere((e) => e.beaconId == beaconId);
    if (newIdx < 0) return;
    final newStatus = state.items[newIdx].status;

    if (previousStatus == newStatus) return;
    if (newStatus == InboxItemStatus.watching) {
      // D9 location toast already explains Needs me → Watching after this
      // process's own forwardCommandCompleted. A second snackbar here duplicates it.
      return;
    }
    if (newStatus != InboxItemStatus.rejected) {
      return;
    }

    emit(
      state.copyWith(
        pendingMovedNudge: InboxBeaconMovedMessage(
          beaconId: beaconId,
          toStatus: newStatus,
        ),
      ),
    );
  }

  void clearPendingMovedNudge() {
    if (state.pendingMovedNudge == null) return;
    emit(state.copyWith(pendingMovedNudge: null));
  }

  @override
  Future<void> close() async {
    _deskRelevantRequests.dispose();
    await _helpOfferChanges.cancel();
    await _forwardCommandCompleted.cancel();
    await _inboxLocalMutations.cancel();
    await _readWatermarkChanges.cancel();
    await _deskRelevantChanges.cancel();
    await _catchUps.cancel();
    return super.close();
  }

  void _onReadWatermarkChanged(String beaconId) {
    if (isClosed) return;
    var changed = false;
    final items = [
      for (final item in state.items)
        if (item.beaconId == beaconId)
          () {
            final resolved = _withResolvedRoomUnread(item);
            changed |= !identical(resolved, item);
            return resolved;
          }()
        else
          item,
    ];
    if (changed) emit(state.copyWith(items: items));
  }

  InboxItem _withResolvedRoomUnread(InboxItem item) {
    final hints = item.roomHints;
    if (hints == null) return item;
    final unread = _inboxCase.resolveRoomUnread(
      beaconId: item.beaconId,
      serverCount: hints.roomUnreadCount,
      serverSeenAt: hints.lastSeenAt,
    );
    if (unread == hints.roomUnreadCount) return item;
    return item.copyWith(
      roomHints: hints.copyWith(roomUnreadCount: unread),
    );
  }

  Future<bool> fetch({
    bool showLoading = true,
    bool showError = true,
  }) => _fetch(showLoading: showLoading, showError: showError);

  Future<bool> _fetch({
    required bool showLoading,
    required bool showError,
    bool shareRefresh = false,
  }) async {
    final existing = _fetchGate;
    if (existing != null) {
      _fetchQueued = true;
      _queuedShareRefresh = shareRefresh;
      return existing.future;
    }

    final gate = Completer<bool>();
    _fetchGate = gate;
    var ok = false;
    try {
      ok = await _runFetch(
        showLoading: showLoading,
        showError: showError,
        shareRefresh: shareRefresh,
      );
      while (_fetchQueued && !isClosed) {
        final shareQueuedRefresh = _queuedShareRefresh;
        _fetchQueued = false;
        ok = await _runFetch(
          showLoading: false,
          showError: false,
          forceFreshInboxRead: !shareQueuedRefresh,
          shareRefresh: shareQueuedRefresh,
        );
      }
    } finally {
      _fetchGate = null;
      if (!gate.isCompleted) {
        gate.complete(ok);
      }
    }
    return ok;
  }

  Future<bool> _runFetch({
    required bool showLoading,
    required bool showError,
    bool forceFreshInboxRead = false,
    bool shareRefresh = false,
  }) async {
    if (showLoading) {
      emit(
        state.copyWith(
          status: StateStatus.isLoading,
          projectionLoaded: false,
        ),
      );
    }
    try {
      final forceFresh =
          forceFreshInboxRead || showLoading || _forceNextInboxRead;
      _forceNextInboxRead = false;
      final raw = await _inboxCase.fetch(
        userId: _userId,
        forceFresh: forceFresh,
        shareRefresh: shareRefresh,
      );
      if (isClosed) return false;
      final items = [
        for (final item in raw) _withResolvedRoomUnread(item),
      ];
      emit(
        state.copyWith(
          items: items,
          status: const StateIsSuccess(),
          projectionLoaded: true,
          projectionFailed: false,
        ),
      );
      _reportInboxActivity();
      return true;
    } catch (e) {
      if (isClosed) return false;
      final projectionFailed = !state.projectionLoaded;
      if (showError) {
        _emitSnackError(e);
        if (projectionFailed != state.projectionFailed) {
          emit(state.copyWith(projectionFailed: projectionFailed));
        }
      } else if (state.isLoading) {
        // Silent refresh must not leave the full-screen spinner up.
        emit(
          state.copyWith(
            status: const StateIsSuccess(),
            projectionFailed: projectionFailed,
          ),
        );
      } else if (projectionFailed != state.projectionFailed) {
        emit(state.copyWith(projectionFailed: projectionFailed));
      }
      return false;
    }
  }

  Future<void> setWatching(String beaconId) async {
    await _updateStatus(beaconId, InboxItemStatus.watching);
  }

  Future<void> stopWatching(String beaconId) async {
    await _updateStatus(beaconId, InboxItemStatus.needsMe);
  }

  /// Takes the item off the list until the server has answered; the result
  /// puts it back.
  void Function() takeOut(String beaconId) {
    final item = state.items.where((e) => e.beaconId == beaconId).firstOrNull;
    if (item == null) return () {};
    _removeInboxItem(beaconId);
    return () {
      if (isClosed || state.items.any((e) => e.beaconId == beaconId)) return;
      emit(state.copyWith(items: [...state.items, item]));
      _reportInboxActivity();
    };
  }

  /// «Can't help» (#486): on a Request the server tells the author, with
  /// [message]. A Post has no author to tell (its rows keep the old write).
  Future<void> reject(String beaconId, {String message = ''}) async {
    final idx = state.items.indexWhere((e) => e.beaconId == beaconId);
    final isPost = idx >= 0 && state.items[idx].beacon?.kind == BeaconKind.post;
    await _updateStatus(
      beaconId,
      InboxItemStatus.rejected,
      rejectionMessage: message,
      cantHelp: !isPost,
    );
  }

  /// Shows what the server then has: a newer decision made elsewhere stays.
  Future<void> unreject(String beaconId) async {
    final idx = state.items.indexWhere((e) => e.beaconId == beaconId);
    try {
      if (idx >= 0 && state.items[idx].beacon?.kind == BeaconKind.post) {
        // A Post was left, not declined: `postReturn` re-admits the viewer.
        await (_postMembershipRepository ??=
                GetIt.I<PostMembershipRepository>())
            .postReturn(beaconId);
      } else {
        await _inboxCase.returnToInbox(beaconId: beaconId);
      }
    } catch (e) {
      _emitSnackError(e);
      return;
    }
    await fetch(showLoading: false, showError: false);
  }

  /// Puts an outcome's tombstone away (card spec §8, amendment A1).
  ///
  /// Two things widened here against the pre-U16b version, both because For
  /// You now shows a × on every outcome kind rather than on statuses 3 and 4
  /// alone:
  ///
  /// * the guard is [InboxItem.isDismissibleOutcome], not
  ///   `isTombstoneVisible` — m0183 made the whole outcome set dismissible
  ///   server-side, so a helping, following or declined row's × must act;
  /// * a beaconId this cubit does not hold is still sent. `helping` is the
  ///   case that forces it: `HelpOfferCreated` removes the row from this
  ///   state, so its tombstone's × would otherwise hit an `indexWhere` miss
  ///   and do nothing at all, silently.
  Future<void> dismissTombstone(String beaconId) async {
    if (beaconId.isEmpty) return;
    final idx = state.items.indexWhere((e) => e.beaconId == beaconId);
    final item = idx < 0 ? null : state.items[idx];
    if (item != null && !item.isDismissibleOutcome) return;
    final dismissedAt = DateTime.now().toUtc();
    try {
      await _inboxCase.dismissTombstone(
        beaconId: beaconId,
        dismissedAt: dismissedAt,
      );
      if (item != null) {
        emit(
          state.copyWith(
            items: [
              ...state.items.sublist(0, idx),
              item.copyWith(tombstoneDismissedAt: dismissedAt),
              ...state.items.sublist(idx + 1),
            ],
            status: const StateIsSuccess(),
          ),
        );
      }
      _reportInboxActivity();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> _updateStatus(
    String beaconId,
    InboxItemStatus status, {
    String rejectionMessage = '',
    bool cantHelp = false,
  }) async {
    final idx = state.items.indexWhere((e) => e.beaconId == beaconId);
    if (idx < 0) return;
    final item = state.items[idx];
    try {
      if (cantHelp) {
        final declined = await _inboxCase.cantHelp(
          beaconId: beaconId,
          message: rejectionMessage,
        );
        if (!declined) {
          // The server refused (the Request closed before you answered, or
          // you are helping): show what is really there.
          await fetch(showLoading: false, showError: false);
          return;
        }
      } else {
        await _inboxCase.setStatus(
          beaconId: beaconId,
          status: status,
          rejectionMessage: rejectionMessage,
        );
      }
      emit(
        state.copyWith(
          items: [
            ...state.items.sublist(0, idx),
            item.copyWith(
              status: status,
              rejectionMessage: rejectionMessage,
            ),
            ...state.items.sublist(idx + 1),
          ],
          status: const StateIsSuccess(),
        ),
      );
      _reportInboxActivity();
    } catch (e) {
      _emitSnackError(e);
    }
  }
}
