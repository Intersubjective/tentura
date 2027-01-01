import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';

import 'home_attention_state.dart';

export 'home_attention_state.dart';

/// Adapts semantic unread attention to the currently loaded home projections.
///
/// Inbox/My Work membership remains presentation state. This cubit never sends
/// a surface label to the domain or server: it queries unread candidate ids,
/// then intersects them locally. Unknown or failed projections suppress all
/// markers so stale UI state cannot manufacture activity.
@Order(3)
@singleton
final class HomeAttentionCubit extends Cubit<HomeAttentionState> {
  HomeAttentionCubit(
    AttentionCase attention,
    this._account,
    this._logger, [
    ConstellationFieldHideCase? hides,
  ]) : _attention = attention,
       super(const HomeAttentionState()) {
    if (hides != null) {
      var confirmed = hides.confirmedRequestIds;
      _hidesSub = hides.changes.listen((_) {
        final ids = hides.confirmedRequestIds;
        if (setEquals(ids, confirmed)) return;
        confirmed = ids;
        unawaited(_attention.refreshRequestIndicators());
      });
    }
    _accountSub = _account.currentAccountChanges.listen(_onAccountChanged);
    _attentionSub = _attention.feedPages.listen((_) => _invalidateMarkers());
    _surfaceSummarySub = _attention.surfaceSummary.listen(_onSurfaceSummary);
    // Attached for good: the dot must be right before Activity is opened.
    _attention.attachFeedSession(AttentionFeedDestinationId.activityStream);
    _activitySub = _attention
        .watchFeedSession(AttentionFeedDestinationId.activityStream)
        .listen(_onActivity);
  }

  static const _maxIdsPerRequest = 500;

  final AttentionCase _attention;
  final AttentionAccountPort _account;
  final Logger _logger;

  StreamSubscription<void>? _hidesSub;
  late final StreamSubscription<String> _accountSub;
  late final StreamSubscription<Object?> _attentionSub;
  late final StreamSubscription<AttentionSurfaceSummary> _surfaceSummarySub;
  late final StreamSubscription<AttentionFeedSession> _activitySub;

  String _accountId = '';
  int _accountGeneration = 0;
  int _projectionGeneration = 0;
  bool _refreshInFlight = false;
  bool _refreshQueued = false;

  void setActiveHomeTab(HomeTab tab) {
    if (state.activeHomeTab == tab) return;
    emit(state.copyWith(activeHomeTab: tab));
  }

  void reportInboxSnapshot({
    required String accountId,
    required Set<String> beaconIds,
    required bool loaded,
  }) {
    if (accountId.isEmpty || accountId != _accountId) return;
    final ids = loaded ? _validIds(beaconIds) : const <String>{};
    if (state.inboxLoaded == loaded && setEquals(state.inboxBeaconIds, ids)) {
      return;
    }
    _projectionGeneration++;
    emit(
      state.copyWith(
        inboxBeaconIds: ids,
        inboxLoaded: loaded,
        unreadBeaconIds: const {},
        markerQueryComplete: false,
      ),
    );
    unawaited(_refreshMarkers());
  }

  void reportMyWorkSnapshot({
    required String accountId,
    required Set<String> beaconIds,
    required bool loaded,
  }) {
    if (accountId.isEmpty || accountId != _accountId) return;
    final ids = loaded ? _validIds(beaconIds) : const <String>{};
    if (state.myWorkLoaded == loaded && setEquals(state.myWorkBeaconIds, ids)) {
      return;
    }
    _projectionGeneration++;
    emit(
      state.copyWith(
        myWorkBeaconIds: ids,
        myWorkLoaded: loaded,
        unreadBeaconIds: const {},
        markerQueryComplete: false,
      ),
    );
    unawaited(_refreshMarkers());
  }

  void _onAccountChanged(String accountId) {
    if (accountId == _accountId) return;
    _accountId = accountId;
    _accountGeneration++;
    _projectionGeneration++;
    _refreshQueued = false;
    emit(
      HomeAttentionState(
        activeHomeTab: state.activeHomeTab,
      ),
    );
  }

  void _onSurfaceSummary(AttentionSurfaceSummary summary) {
    if (state.surfaceMyDeskDot == summary.myDeskDot &&
        state.surfaceMyDeskCount == summary.myDeskCount &&
        state.surfaceForYouDot == summary.forYouDot &&
        state.surfaceSummaryLoaded) {
      return;
    }
    emit(
      state.copyWith(
        surfaceMyDeskDot: summary.myDeskDot,
        surfaceMyDeskCount: summary.myDeskCount,
        surfaceForYouDot: summary.forYouDot,
        surfaceSummaryLoaded: true,
      ),
    );
  }

  void _onActivity(AttentionFeedSession session) {
    final items = session.pages[session.activeView]?.items ?? const [];
    emit(
      state.copyWith(
        hasUnseenOutsideRequests: items.any(
          (receipt) =>
              (receipt.beaconId ?? '').isEmpty &&
              !receipt.isSeen &&
              isInUnreadView(receipt),
        ),
      ),
    );
  }

  void _invalidateMarkers() {
    _projectionGeneration++;
    if (state.unreadBeaconIds.isNotEmpty || state.markerQueryComplete) {
      emit(
        state.copyWith(
          unreadBeaconIds: const {},
          markerQueryComplete: false,
        ),
      );
    }
    unawaited(_refreshMarkers());
  }

  Future<void> _refreshMarkers() async {
    if (_accountId.isEmpty || !state.inboxLoaded || !state.myWorkLoaded) {
      return;
    }
    if (_refreshInFlight) {
      _refreshQueued = true;
      return;
    }

    final candidates = {
      ...state.inboxBeaconIds,
      ...state.myWorkBeaconIds,
    };
    if (candidates.isEmpty) {
      emit(
        state.copyWith(
          unreadBeaconIds: const {},
          markerQueryComplete: true,
        ),
      );
      return;
    }

    _refreshInFlight = true;
    final accountGeneration = _accountGeneration;
    final projectionGeneration = _projectionGeneration;
    try {
      final unread = <String>{};
      final ids = candidates.toList(growable: false);
      for (var offset = 0; offset < ids.length; offset += _maxIdsPerRequest) {
        final nextOffset = offset + _maxIdsPerRequest;
        final end = nextOffset < ids.length ? nextOffset : ids.length;
        unread.addAll(
          await _attention.unreadForBeacons(ids.sublist(offset, end).toSet()),
        );
      }
      if (isClosed ||
          accountGeneration != _accountGeneration ||
          projectionGeneration != _projectionGeneration) {
        return;
      }
      emit(
        state.copyWith(
          unreadBeaconIds: unread.intersection(candidates),
          markerQueryComplete: true,
        ),
      );
    } catch (error, stackTrace) {
      if (!isClosed &&
          accountGeneration == _accountGeneration &&
          projectionGeneration == _projectionGeneration) {
        emit(
          state.copyWith(
            unreadBeaconIds: const {},
            markerQueryComplete: false,
          ),
        );
        _logger.warning(
          'Home attention marker refresh failed',
          error,
          stackTrace,
        );
      }
    } finally {
      _refreshInFlight = false;
      if (_refreshQueued && !isClosed) {
        _refreshQueued = false;
        unawaited(_refreshMarkers());
      }
    }
  }

  static Set<String> _validIds(Set<String> ids) => {
    for (final id in ids)
      if (id.isNotEmpty) id,
  };

  @override
  @disposeMethod
  Future<void> close() async {
    await _hidesSub?.cancel();
    await _accountSub.cancel();
    await _attentionSub.cancel();
    await _surfaceSummarySub.cancel();
    await _activitySub.cancel();
    _attention.detachFeedSession(AttentionFeedDestinationId.activityStream);
    return super.close();
  }
}
