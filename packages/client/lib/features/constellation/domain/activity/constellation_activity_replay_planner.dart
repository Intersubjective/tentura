import '../entity/constellation_activity.dart';
import 'constellation_activity_pacing.dart';

/// One point of the replay clock: the server time shown at a replay position.
typedef _Mark = ({Duration position, DateTime time});

/// The last 24 h placed on a short replay.
final class ConstellationActivityReplayPlan {
  const ConstellationActivityReplayPlan._(this.starts, this._marks);

  /// Impulse starts as replay positions, earliest first.
  final List<ConstellationActivityStart> starts;

  /// From the beginning to the end of the replay, neither value going back.
  final List<_Mark> _marks;

  /// The server time (UTC) shown at the replay position [position].
  DateTime serverTimeAt(Duration position) {
    var from = _marks.first;
    for (final to in _marks.skip(1)) {
      if (position < to.position) {
        final part =
            (position - from.position).inMicroseconds /
            (to.position - from.position).inMicroseconds;
        final span = to.time.difference(from.time).inMicroseconds;
        return from.time.add(Duration(microseconds: (span * part).round()));
      }
      from = to;
    }
    return from.time;
  }
}

/// Places one replay answer on [length]. A position follows partly the clock
/// time of an event and mostly its rank among the events, so that quiet hours
/// pass quickly.
final class ConstellationActivityReplayPlanner {
  const ConstellationActivityReplayPlanner();

  static const length = Duration(seconds: 25);
  static const _window = Duration(hours: 24);
  static const _clockShare = 0.34;

  /// A start that limits would delay longer than this is left out, so that
  /// impulses stay close to the time on the replay clock.
  static const _maxDelay = Duration(seconds: 1);

  ConstellationActivityReplayPlan plan(ConstellationActivity activity) {
    final begin = activity.asOf.subtract(_window);
    final events = [...activity.events]
      ..sort((a, b) => a.slot.compareTo(b.slot));
    final lastStart = length - ConstellationActivityPacing.impulse;

    final starts = <ConstellationActivityStart>[];
    final marks = <_Mark>[(position: Duration.zero, time: begin)];
    for (final (rank, event) in events.indexed) {
      // The oldest slot may have begun before the window.
      final time = event.slot.isBefore(begin) ? begin : event.slot;
      final byClock =
          time.difference(begin).inMicroseconds / _window.inMicroseconds;
      final byOrder = (rank + 0.5) / events.length;
      final position =
          length * (_clockShare * byClock + (1 - _clockShare) * byOrder);
      marks.add((position: position, time: time));

      final from = position < lastStart ? position : lastStart;
      final until = from + _maxDelay;
      final at = ConstellationActivityPacing.replay.firstStart(
        event,
        starts,
        from: from,
        until: until < lastStart ? until : lastStart,
      );
      if (at != null) starts.add((at: at, event: event));
    }
    marks.add((position: length, time: activity.asOf));
    starts.sort((a, b) => a.at.compareTo(b.at));

    return ConstellationActivityReplayPlan._(
      List.unmodifiable(starts),
      marks,
    );
  }
}
