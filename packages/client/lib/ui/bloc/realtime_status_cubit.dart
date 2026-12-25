import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';

import 'realtime_status_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'realtime_status_state.dart';

/// How long the socket may stay out before the one-time paused notice (#1061).
const kRealtimePausedNoticeDelay = Duration(seconds: 10);

/// Offline must persist this long before the banner appears (#1371).
const kOfflineBannerShowDelay = Duration(seconds: 3);

/// How long the post-recovery «back online» banner stays visible (#1371).
const kBackOnlineBannerDuration = Duration(seconds: 2);

/// Global presentation state for actionable realtime transport outages.
@singleton
final class RealtimeStatusCubit extends Cubit<RealtimeStatusState> {
  RealtimeStatusCubit(
    RealtimeSyncCase realtime,
    NetworkReachabilityPort reachability,
  ) : this.forTesting(
        realtime,
        pausedDelay: kRealtimePausedNoticeDelay,
        offlineBannerDelay: kOfflineBannerShowDelay,
        backOnlineBannerDuration: kBackOnlineBannerDuration,
        reachability: reachability,
      );

  @visibleForTesting
  RealtimeStatusCubit.forTesting(
    RealtimeSyncCase realtime, {
    required Duration pausedDelay,
    Duration offlineBannerDelay = kOfflineBannerShowDelay,
    Duration backOnlineBannerDuration = kBackOnlineBannerDuration,
    NetworkReachabilityPort? reachability,
    // Keep the public testing seam free of a private named parameter.
    // ignore: prefer_initializing_formals
  }) : _pausedDelay = pausedDelay,
       // Public testing seam; not `this._offlineBannerDelay`.
       // ignore: prefer_initializing_formals
       _offlineBannerDelay = offlineBannerDelay,
       // Public testing seam; not `this._backOnlineBannerDuration`.
       // ignore: prefer_initializing_formals
       _backOnlineBannerDuration = backOnlineBannerDuration,
       super(const RealtimeStatusState()) {
    _statusSub = realtime.connectionStatuses.listen(
      _onStatus,
      cancelOnError: false,
    );
    _catchUpSub = realtime.catchUps.listen(_onCatchUp, cancelOnError: false);
    if (reachability != null) {
      _reachabilityOffline = !reachability.isOnline;
      if (_reachabilityOffline) {
        _scheduleOfflineBanner();
      }
      _reachabilitySub = reachability.onlineChanges.listen(_onOnline);
    }
  }

  final Duration _pausedDelay;
  final Duration _offlineBannerDelay;
  final Duration _backOnlineBannerDuration;
  late final StreamSubscription<RealtimeConnectionStatus> _statusSub;
  late final StreamSubscription<RealtimeCatchUp> _catchUpSub;
  StreamSubscription<bool>? _reachabilitySub;
  Timer? _pausedTimer;
  Timer? _offlineBannerTimer;
  Timer? _backOnlineBannerTimer;
  bool _reachabilityOffline = false;
  RealtimeConnectionStatus? _connection;
  bool _hasAuthenticated = false;
  bool _appHidden = false;

  /// No banner delay runs while nobody can see the app. Banners already on
  /// screen stay: their outage is not over.
  void onAppHidden() {
    _appHidden = true;
    _cancelPausedTimer();
    _offlineBannerTimer?.cancel();
  }

  /// An outage that is still going on gets its full banner delay from now.
  void onAppReturned() {
    _appHidden = false;
    if (_reachabilityOffline) _scheduleOfflineBanner();
    _schedulePausedBanner();
  }

  bool get _isBound {
    final connection = _connection;
    return connection != null &&
        connection.phase != RealtimeConnectionPhase.unbound &&
        connection.accountId?.isNotEmpty == true;
  }

  void _onOnline(bool online) {
    _reachabilityOffline = !online;
    if (isClosed) return;
    if (online) {
      _offlineBannerTimer?.cancel();
      _offlineBannerTimer = null;
      if (state.showOfflineBanner) {
        if (state.showPausedBanner) {
          // HTTP can come back before realtime; let catch-up own the pulse.
          emit(_copyReachability(showOfflineBanner: false));
        } else {
          _showBackOnline(showOfflineBanner: false);
        }
      }
      return;
    }
    _backOnlineBannerTimer?.cancel();
    _scheduleOfflineBanner();
    if (state.showBackOnlineBanner)
      emit(_copyReachability(showBackOnline: false));
  }

  void _showBackOnline({bool? showOfflineBanner, bool? showPausedBanner}) {
    _backOnlineBannerTimer?.cancel();
    emit(
      _copyReachability(
        showOfflineBanner: showOfflineBanner,
        showPausedBanner: showPausedBanner,
        showBackOnline: true,
      ),
    );
    _backOnlineBannerTimer = Timer(_backOnlineBannerDuration, () {
      if (!isClosed && state.showBackOnlineBanner) {
        emit(_copyReachability(showBackOnline: false));
      }
    });
  }

  void _scheduleOfflineBanner() {
    if (_appHidden) return;
    if (state.showOfflineBanner || _offlineBannerDelay == Duration.zero) {
      if (_reachabilityOffline && !state.showOfflineBanner) {
        emit(_copyReachability(showOfflineBanner: true));
      }
      return;
    }
    _offlineBannerTimer?.cancel();
    _offlineBannerTimer = Timer(_offlineBannerDelay, () {
      if (!isClosed && _reachabilityOffline) {
        emit(_copyReachability(showOfflineBanner: true));
      }
    });
  }

  RealtimeStatusState _copyReachability({
    RealtimeConnectionPhase? phase,
    bool? showPausedBanner,
    bool? showOfflineBanner,
    bool? showBackOnline,
  }) => RealtimeStatusState(
    phase: phase ?? state.phase,
    showPausedBanner: showPausedBanner ?? state.showPausedBanner,
    showOfflineBanner: showOfflineBanner ?? state.showOfflineBanner,
    showBackOnlineBanner: showBackOnline ?? state.showBackOnlineBanner,
  );

  void _onStatus(RealtimeConnectionStatus status) {
    final wasSameAccount = _connection?.accountId == status.accountId;
    _connection = status;
    final phase = status.phase;
    final bound = _isBound;
    if (!bound || !wasSameAccount) {
      _hasAuthenticated = false;
      _cancelPausedTimer();
    }
    if (!bound || status.isAuthenticated) {
      _cancelPausedTimer();
      // Initial authentication has no catch-up; a reconnect does.
      emit(
        _copyReachability(
          phase: phase,
          showPausedBanner:
              bound && _hasAuthenticated && state.showPausedBanner,
        ),
      );
      _hasAuthenticated = bound;
      return;
    }
    emit(
      _copyReachability(
        phase: phase,
        showPausedBanner: wasSameAccount && state.showPausedBanner,
      ),
    );
    _schedulePausedBanner();
  }

  void _schedulePausedBanner() {
    if (_appHidden ||
        !_isBound ||
        state.showPausedBanner ||
        state.phase == RealtimeConnectionPhase.authenticated) {
      return;
    }
    _pausedTimer ??= Timer(_pausedDelay, () {
      _pausedTimer = null;
      if (!isClosed) emit(_copyReachability(showPausedBanner: true));
    });
  }

  void _onCatchUp(RealtimeCatchUp catchUp) {
    final connection = _connection;
    if (!state.showPausedBanner ||
        !catchUp.isReconnect ||
        connection == null ||
        !connection.isAuthenticated ||
        connection.accountId != catchUp.accountId ||
        connection.connectionEpoch != catchUp.connectionEpoch) {
      return;
    }
    _showBackOnline(showPausedBanner: false);
  }

  void _cancelPausedTimer() {
    _pausedTimer?.cancel();
    _pausedTimer = null;
  }

  @override
  @disposeMethod
  Future<void> close() async {
    _cancelPausedTimer();
    _offlineBannerTimer?.cancel();
    _backOnlineBannerTimer?.cancel();
    await _statusSub.cancel();
    await _catchUpSub.cancel();
    await _reachabilitySub?.cancel();
    return super.close();
  }
}
