import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../domain/activity/constellation_activity_pacing.dart';
import '../../domain/activity/constellation_activity_session.dart';
import '../../domain/entity/constellation_activity.dart';
import 'constellation_activity_geometry.dart';

// Phases of Field activity impulses (Appendix A of
// docs/plans/activity-edges-plan.md). Times count from the planned start of an
// impulse, or from its landing where that is said.

const _flashLength = Duration(milliseconds: 460);

/// The sender flash gathers: its distance from the body in logical pixels, and
/// its reach to each side of the departure point in radians.
const _flashFar = 4.5;
const _flashNear = 3.0;
const _flashMaxReach = 1.6;
const _flashMinReach = 0.4;

const _travelBegin = Duration(milliseconds: 160);
const _travelBaseSeconds = 0.55;
const _travelSpeed = 520.0;
const _minTravelSeconds = 0.75;
const _maxTravelSeconds = 1.10;
const _linearShare = 0.55;

const _pointAppears = Duration(milliseconds: 140);
const _pointAbsorbed = Duration(milliseconds: 200);

const _outlineLead = Duration(milliseconds: 120);
const _outlineLength = Duration(milliseconds: 850);
const _outlineNear = 2.5;
const _outlineFar = 6.0;

/// The fibre is the last thing to go, so it ends the impulse.
const _fibreAfterLanding = Duration(milliseconds: 750);

/// How far, in radians, an outline reaches to each side of its contact, when
/// it begins and when it ends.
const kConstellationActivityOutlineMinSpread = 0.7;
const kConstellationActivityOutlineMaxSpread = 1.8;

/// Quiet and an unread pulse put out what is lit within this time.
const _fadeOut = Duration(milliseconds: 180);

/// A start found later than this is skipped.
const _maxLateness = Duration(milliseconds: 1500);

/// An unread pulse older than this when an impulse starts leaves its outline
/// alone.
const _unreadPulseMemory = ConstellationActivityPacing.impulse;

/// The route of an impulse that is due, or null if it must not play.
typedef ConstellationActivityRouteResolver =
    ConstellationActivityRoute? Function(ConstellationActivityStart start);

/// Turns planned starts into active impulses with their phases.
///
/// It has no clock: whoever owns the ticker passes the elapsed time to [tick].
/// [repaint] fires when something visible changed, [nextDeadline] when the
/// next planned start is another one.
final class ConstellationActivityTimeline extends ChangeNotifier
    implements ConstellationActivityOutput {
  ConstellationActivityTimeline({
    required this._resolve,
  });

  final ConstellationActivityRouteResolver _resolve;

  /// Earliest first.
  final _starts = <ConstellationActivityStart>[];
  final _impulses = <ConstellationActivityImpulse>[];
  final _nextDeadline = ValueNotifier<Duration?>(null);

  /// The latest unread pulse of each Request.
  final _unreadPulses = <String, Duration>{};

  /// Time of the latest frame.
  Duration _elapsed = Duration.zero;
  bool _quiet = false;

  Listenable get repaint => this;

  ValueListenable<Duration?> get nextDeadline => _nextDeadline;

  bool get isAnimating => _impulses.isNotEmpty;

  List<ConstellationActivityImpulse> get impulses =>
      List.unmodifiable(_impulses);

  /// One for each Request that is lit.
  List<ConstellationActivityOutline> get outlines {
    final arrivals = <String, List<ConstellationActivityImpulse>>{};
    for (final impulse in _impulses) {
      if (impulse._outlineStrength > 0) {
        (arrivals[impulse.event.beaconId] ??= []).add(impulse);
      }
    }
    return [
      for (final MapEntry(:key, :value) in arrivals.entries)
        ConstellationActivityOutline._(key, value),
    ];
  }

  @override
  void add(ConstellationActivityStart start) {
    _starts
      ..add(start)
      ..sort((a, b) => a.at.compareTo(b.at));
    _updateDeadline();
  }

  /// Takes the impulses of [pairs] away at once, planned and active.
  @override
  void removePairs(Set<ConstellationActivityPair> pairs) {
    bool isRemoved(ConstellationActivityEvent event) => pairs.contains(
      (personId: event.personId, beaconId: event.beaconId),
    );

    final active = _impulses.length;
    _starts.removeWhere((start) => isRemoved(start.event));
    _impulses.removeWhere((impulse) => isRemoved(impulse.event));
    _updateDeadline();
    if (_impulses.length != active) notifyListeners();
  }

  /// Quiet puts out the active impulses for good, counted from the latest
  /// frame, and drops the starts that become due while it holds.
  void setQuiet(bool quiet) {
    _quiet = quiet;
    if (!quiet) return;
    for (final impulse in _impulses) {
      impulse._quietAt ??= _elapsed;
    }
  }

  /// An unread pulse began on a Request; it replaces the outline there.
  void unreadPulse(String beaconId, {required Duration at}) {
    _unreadPulses[beaconId] = at;
    for (final impulse in _impulses) {
      if (impulse.event.beaconId == beaconId) impulse._unreadPulseAt ??= at;
    }
  }

  /// Moves the active impulses with the map.
  void translate(Offset offset) {
    if (_impulses.isEmpty) return;
    for (final impulse in _impulses) {
      impulse._route = impulse._route.translate(offset);
    }
    notifyListeners();
  }

  /// Shows the frame at [elapsed].
  void tick(Duration elapsed) {
    _elapsed = elapsed;
    final wasAnimating = isAnimating;
    _beginDueStarts();
    final hasChanged = wasAnimating || isAnimating;
    for (final impulse in _impulses) {
      impulse._elapsed = elapsed;
    }
    _impulses.removeWhere((impulse) => impulse._isOver);
    _updateDeadline();
    if (hasChanged) notifyListeners();
  }

  void _beginDueStarts() {
    final due = _starts.takeWhile((start) => start.at <= _elapsed).toList();
    _starts.removeRange(0, due.length);
    if (_quiet) return;
    for (final start in due) {
      if (_elapsed - start.at > _maxLateness) continue;
      final route = _resolve(start);
      if (route == null) continue;
      final pulse = _unreadPulses[start.event.beaconId];
      _impulses.add(
        ConstellationActivityImpulse._(
          start,
          route,
          elapsed: _elapsed,
          unreadPulseAt: pulse != null && start.at - pulse <= _unreadPulseMemory
              ? pulse
              : null,
        ),
      );
    }
  }

  void _updateDeadline() => _nextDeadline.value = _starts.firstOrNull?.at;

  @override
  void dispose() {
    _nextDeadline.dispose();
    super.dispose();
  }
}

/// An active impulse as the latest frame shows it. Strengths are 0 to 1,
/// before the factors of the theme.
final class ConstellationActivityImpulse {
  ConstellationActivityImpulse._(
    ConstellationActivityStart start,
    this._route, {
    required this._elapsed,
    required this._unreadPulseAt,
  }) : event = start.event,
       _at = start.at,
       _landing = start.at + _travelBegin + _travelTime(_route.length);

  final ConstellationActivityEvent event;
  final Duration _at;
  final Duration _landing;

  ConstellationActivityRoute _route;
  Duration _elapsed;

  /// When quiet began to put the impulse out.
  Duration? _quietAt;

  /// When the first unread pulse that concerns the outline began.
  Duration? _unreadPulseAt;

  ConstellationActivityRoute get route => _route;

  /// How far the point has come along the [route].
  double get headDistance {
    final begin = _at + _travelBegin;
    final u = _progress(begin, _landing - begin);
    final eased = (1 - math.cos(math.pi * u)) / 2;
    return route.length * (_linearShare * u + (1 - _linearShare) * eased);
  }

  Offset get head => route.pointAt(headDistance);

  double get pointStrength =>
      _presence *
      _progress(_at + _travelBegin, _pointAppears) *
      (1 - _progress(_landing, _pointAbsorbed));

  /// Swells and fades.
  double get flashStrength => _presence * math.sin(math.pi * _flashProgress);

  /// How far outside the departure body the flash is, in logical pixels.
  double get flashDistance =>
      lerpDouble(_flashFar, _flashNear, _flashProgress)!;

  /// How far, in radians, the flash reaches to each side of the departure.
  double get flashReach =>
      lerpDouble(_flashMaxReach, _flashMinReach, _flashProgress)!;

  double get _flashProgress => _progress(_at, _flashLength);

  double get fibreStrength =>
      _presence * (1 - _progress(_landing, _fibreAfterLanding));

  bool get _isOver =>
      _elapsed >= _landing + _fibreAfterLanding || _presence == 0;

  /// What quiet leaves of the impulse.
  double get _presence => _remainingSince(_quietAt);

  Duration get _outlineBegin => _landing - _outlineLead;

  double get _outlineProgress => _progress(_outlineBegin, _outlineLength);

  double get _outlineDistance =>
      lerpDouble(_outlineNear, _outlineFar, _outlineProgress)!;

  /// Strength of the outline at its contact, strongest at the landing.
  double get _outlineStrength {
    final pulseAt = _unreadPulseAt;
    if (pulseAt != null && pulseAt <= _outlineBegin) return 0;
    return _presence *
        _remainingSince(pulseAt) *
        _progress(_outlineBegin, _outlineLead) *
        (1 - _progress(_landing, _outlineLength - _outlineLead));
  }

  double _outlineStrengthAt(double angle) =>
      _outlineStrength * (1 + math.cos(math.pi * _outlineFarnessAt(angle))) / 2;

  /// 0 at the contact, 1 where the outline ends.
  double _outlineFarnessAt(double angle) {
    final spread = lerpDouble(
      kConstellationActivityOutlineMinSpread,
      kConstellationActivityOutlineMaxSpread,
      _outlineProgress,
    )!;
    final turn = (angle - route.litAngle) % (2 * math.pi);
    final offContact = math.min(turn, 2 * math.pi - turn);
    return math.min(offContact / spread, 1);
  }

  /// Share of [length] that has passed since [begin], 0 to 1.
  double _progress(Duration begin, Duration length) =>
      ((_elapsed - begin).inMicroseconds / length.inMicroseconds).clamp(0, 1);

  /// 1 without a fade-out, else what is left of one that began at [begin].
  double _remainingSince(Duration? begin) =>
      begin == null ? 1 : 1 - _progress(begin, _fadeOut);

  static Duration _travelTime(double length) {
    final seconds = (_travelBaseSeconds + length / _travelSpeed).clamp(
      _minTravelSeconds,
      _maxTravelSeconds,
    );
    return Duration(
      microseconds: (seconds * Duration.microsecondsPerSecond).round(),
    );
  }
}

/// The lit outline of one Request, from all impulses that arrive there.
final class ConstellationActivityOutline {
  ConstellationActivityOutline._(this.beaconId, this._arrivals);

  final String beaconId;

  /// Lit ones only, never empty.
  final List<ConstellationActivityImpulse> _arrivals;

  ConstellationActivityShape get shape => _arrivals.last.route.outline;

  bool get isSelected => _arrivals.last.route.isTargetSelected;

  /// How far outside the [shape] the outline is, in logical pixels. Several
  /// arrivals share a mean by strength, so none makes it jump as it comes or
  /// goes.
  double get distance {
    var sum = 0.0;
    var weight = 0.0;
    for (final arrival in _arrivals) {
      sum += arrival._outlineDistance * arrival._outlineStrength;
      weight += arrival._outlineStrength;
    }
    return sum / weight;
  }

  /// The strongest of the arrivals at [angle] (radians, from the centre of
  /// the [shape]).
  double strengthAt(double angle) =>
      _strongestAt(angle)._outlineStrengthAt(angle);

  /// How far [angle] is from the contact of the strongest arrival there: 0 at
  /// the contact, 1 where its outline ends.
  double farnessAt(double angle) =>
      _strongestAt(angle)._outlineFarnessAt(angle);

  ConstellationActivityImpulse _strongestAt(double angle) => _arrivals.reduce(
    (a, b) => b._outlineStrengthAt(angle) > a._outlineStrengthAt(angle) ? b : a,
  );
}
