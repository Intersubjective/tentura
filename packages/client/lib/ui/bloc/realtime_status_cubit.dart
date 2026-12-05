import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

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
  StreamSubscription<bool>? _reachabilitySub;
  Timer? _pausedTimer;
  Timer? _offlineBannerTimer;
  Timer? _backOnlineBannerTimer;
  int _statusGeneration = 0;
  bool _reachabilityOffline = false;

  bool _pausedEpisodeNoticeArmed = true;

  void _onOnline(bool online) {
    _reachabilityOffline = !online;
    if (isClosed) return;
    if (online) {
      _offlineBannerTimer?.cancel();
      _offlineBannerTimer = null;
      if (state.showOfflineBanner) {
        _backOnlineBannerTimer?.cancel();
        emit(_copyReachability(showOfflineBanner: false, showBackOnline: true));
        _backOnlineBannerTimer = Timer(_backOnlineBannerDuration, () {
          if (!isClosed && state.showBackOnlineBanner) {
            emit(_copyReachability(showBackOnline: false));
          }
        });
      } else {
        _backOnlineBannerTimer?.cancel();
        emit(_copyReachability(showBackOnline: false));
      }
      return;
    }
    _backOnlineBannerTimer?.cancel();
    _scheduleOfflineBanner();
    emit(_copyReachability());
  }

  void _scheduleOfflineBanner() {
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
    final generation = ++_statusGeneration;
    _pausedTimer?.cancel();
    final phase = status.phase;
    if (phase == RealtimeConnectionPhase.authenticated ||
        phase == RealtimeConnectionPhase.unbound ||
        status.accountId == null ||
        status.accountId!.isEmpty) {
      _pausedEpisodeNoticeArmed = true;
      emit(_copyReachability(phase: phase, showPausedBanner: false));
      return;
    }
    if (!_pausedEpisodeNoticeArmed) {
      emit(_copyReachability(phase: phase, showPausedBanner: true));
      return;
    }
    emit(_copyReachability(phase: phase));
    _pausedTimer = Timer(_pausedDelay, () {
      if (!isClosed && generation == _statusGeneration) {
        _pausedEpisodeNoticeArmed = false;
        emit(_copyReachability(phase: phase, showPausedBanner: true));
      }
    });
  }

  @override
  @disposeMethod
  Future<void> close() async {
    _statusGeneration++;
    _pausedTimer?.cancel();
    _offlineBannerTimer?.cancel();
    _backOnlineBannerTimer?.cancel();
    await _statusSub.cancel();
    await _reachabilitySub?.cancel();
    return super.close();
  }
}
