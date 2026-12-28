import '../entity/constellation_activity.dart';

/// The person and the Request of an event.
typedef ConstellationActivityPair = ({String personId, String beaconId});

/// What makes two events of two answers the same event.
typedef ConstellationActivityIdentity = ({
  String personId,
  String beaconId,
  DateTime slot,
});

/// An impulse planned `at` a moment on the time axis of its planner.
typedef ConstellationActivityStart = ({
  Duration at,
  ConstellationActivityEvent event,
});

/// At most `count` starts in any stretch of time of length `within`.
typedef ConstellationActivityCap = ({int count, Duration within});

/// How close together impulses may start.
enum ConstellationActivityPacing {
  live(
    samePair: Duration(seconds: 60),
    sameObject: Duration(seconds: 6),
    anyTwo: Duration(milliseconds: 2500),
    caps: [
      (count: 6, within: Duration(minutes: 1)),
      (count: 2, within: impulse),
    ],
  ),
  replay(
    samePair: Duration(milliseconds: 2200),
    sameObject: Duration(milliseconds: 500),
    anyTwo: Duration(milliseconds: 200),
    caps: [
      // The whole replay, so this is its total.
      (count: 90, within: Duration(seconds: 25)),
      (count: 6, within: impulse),
    ],
  );

  const ConstellationActivityPacing({
    required this.samePair,
    required this.sameObject,
    required this.anyTwo,
    required this.caps,
  });

  /// How long an impulse is taken to last. A cap over this length limits the
  /// number of impulses at once.
  static const impulse = Duration(milliseconds: 2100);

  final Duration samePair;
  final Duration sameObject;
  final Duration anyTwo;
  final List<ConstellationActivityCap> caps;

  /// The first moment from [from] to [until], both included, at which [event]
  /// may start beside the [planned] starts, or null if there is none.
  Duration? firstStart(
    ConstellationActivityEvent event,
    Iterable<ConstellationActivityStart> planned, {
    required Duration from,
    required Duration until,
  }) {
    var at = from;
    while (at <= until) {
      final later =
          _pastNeighbour(event, planned, at) ?? _pastFullCap(planned, at);
      if (later == null) return at;
      at = later;
    }
    return null;
  }

  /// A later moment to try if [at] is too close to one of the [planned]
  /// starts.
  Duration? _pastNeighbour(
    ConstellationActivityEvent event,
    Iterable<ConstellationActivityStart> planned,
    Duration at,
  ) {
    for (final other in planned) {
      final gap = other.event.beaconId != event.beaconId
          ? anyTwo
          : other.event.personId == event.personId
          ? samePair
          : sameObject;
      if ((at - other.at).abs() < gap) return other.at + gap;
    }
    return null;
  }

  /// A later moment to try if a start at [at] would exceed a cap. [at] differs
  /// from every planned start, and these keep the caps among themselves.
  Duration? _pastFullCap(
    Iterable<ConstellationActivityStart> planned,
    Duration at,
  ) {
    final times = [for (final start in planned) start.at, at]..sort();
    for (final (:count, :within) in caps) {
      for (var i = 0; i + count < times.length; i++) {
        if (times[i + count] - times[i] >= within) continue;
        return times[i] < at ? times[i] + within : times[i + 1];
      }
    }
    return null;
  }
}
