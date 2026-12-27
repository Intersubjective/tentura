import 'dart:async';

import 'package:tentura/domain/port/elapsed_clock_port.dart';
import 'package:tentura/domain/port/wake_up_port.dart';

import '../entity/constellation_activity.dart';
import '../use_case/constellation_activity_case.dart';
import 'constellation_activity_live_planner.dart';
import 'constellation_activity_pacing.dart';

/// The session schedules starts; the timeline owns them from then on.
abstract interface class ConstellationActivityOutput {
  void add(ConstellationActivityStart start);

  /// Removes both pending and active impulses.
  void removePairs(Set<ConstellationActivityPair> pairs);
}

/// Polls while the Field can show live activity. Each uninterrupted stretch
/// has its own planner and in-flight read, even for the same account.
final class ConstellationActivitySession {
  ConstellationActivitySession({
    required this._activity,
    required this._clock,
    required this._wakeUp,
    required this._output,
    required String viewerId,
    required bool accountReady,
    required bool visible,
    required bool tickersEnabled,
    required bool mapMode,
    required bool settingOn,
    required bool reduceMotion,
    required List<String> beaconIds,
    required Set<String> onScreenIds,
    required Set<ConstellationActivityPair> allowedPairs,
  }) {
    update(
      viewerId: viewerId,
      accountReady: accountReady,
      visible: visible,
      tickersEnabled: tickersEnabled,
      mapMode: mapMode,
      settingOn: settingOn,
      reduceMotion: reduceMotion,
      beaconIds: beaconIds,
      onScreenIds: onScreenIds,
      allowedPairs: allowedPairs,
    );
  }

  static const _period = Duration(seconds: 40);
  static const _maxIds = 400;

  final ConstellationActivityCase _activity;
  final ElapsedClockPort _clock;
  final WakeUpPort _wakeUp;
  final ConstellationActivityOutput _output;

  _LiveGeneration? _live;
  bool _disposed = false;
  List<String> _ids = const [];
  Set<ConstellationActivityPair> _allowed = const {};

  /// [visible] combines screen and tab/app visibility. A map change alone
  /// affects pending impulses and the next poll, not the poll cadence.
  void update({
    required String viewerId,
    required bool accountReady,
    required bool visible,
    required bool tickersEnabled,
    required bool mapMode,
    required bool settingOn,
    required bool reduceMotion,
    required List<String> beaconIds,
    required Set<String> onScreenIds,
    required Set<ConstellationActivityPair> allowedPairs,
  }) {
    if (_disposed) return;
    final enabled =
        accountReady &&
        visible &&
        tickersEnabled &&
        mapMode &&
        settingOn &&
        !reduceMotion;
    if (!enabled || _live?.planner.viewerId != viewerId) _stop();
    if (!enabled) return;

    _ids = _selectIds(beaconIds, onScreenIds);
    final removed = _allowed.difference(allowedPairs);
    _allowed = Set.unmodifiable(allowedPairs);
    if (removed.isNotEmpty) _output.removePairs(removed);

    if (_live == null) {
      final live = _LiveGeneration(viewerId, _clock.elapsed);
      _live = live;
      _poll(live);
    }
  }

  static List<String> _selectIds(List<String> ids, Set<String> onScreen) {
    final unique = ids.toSet().toList();
    if (unique.length <= _maxIds) return unique;
    unique.sort((a, b) {
      final visible = onScreen.contains(a);
      if (visible == onScreen.contains(b)) return a.compareTo(b);
      return visible ? -1 : 1;
    });
    return unique.take(_maxIds).toList();
  }

  void _poll(_LiveGeneration live) {
    if (_live != live) return;
    // Stay on the original grid even when a wake-up runs late. A missed
    // poll is never queued behind the open read.
    final elapsed = _clock.elapsed - live.since;
    final periods = elapsed.inMicroseconds ~/ _period.inMicroseconds;
    final next = _period * (periods + 1);
    live.timer = _wakeUp.schedule(next - elapsed, () => _poll(live));
    if (!live.reading && _ids.isNotEmpty) unawaited(_read(live));
  }

  Future<void> _read(_LiveGeneration live) async {
    live.reading = true;
    final ConstellationActivity? answer;
    try {
      answer = await _activity.fetch(beaconIds: _ids, replay: false);
    } on Object {
      // Live activity is optional. Even a rate limit leaves the next poll
      // and the starts already handed to the timeline unchanged.
      return;
    } finally {
      live.reading = false;
    }
    if (_live != live || answer == null) return;
    live.planner.add(
      answer,
      now: _clock.elapsed,
      dueFrom: live.since,
      allowedPairs: _allowed,
    );
    live.planner.takeStarts().forEach(_output.add);
  }

  void _stop() {
    final live = _live;
    if (live == null) return;
    _live = null;
    live.timer?.cancel();
    // Every hand-off belongs to an allowed pair; revoked pairs have already
    // been removed from the timeline.
    _output.removePairs(_allowed);
    _allowed = const {};
    _ids = const [];
  }

  void dispose() {
    _disposed = true;
    _stop();
  }
}

final class _LiveGeneration {
  _LiveGeneration(String viewerId, this.since)
    : planner = ConstellationActivityLivePlanner(viewerId: viewerId);

  final Duration since;
  final ConstellationActivityLivePlanner planner;
  WakeUpHandle? timer;
  bool reading = false;
}
