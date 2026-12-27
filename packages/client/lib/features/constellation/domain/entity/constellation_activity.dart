import 'package:meta/meta.dart';

/// Someone was active on a Request in the time slot that starts at [slot]
/// (UTC, server clock).
@immutable
final class ConstellationActivityEvent {
  const ConstellationActivityEvent({
    required this.personId,
    required this.beaconId,
    required this.slot,
  });

  final String personId;
  final String beaconId;
  final DateTime slot;
}

/// What the server answers: its clock and the events, newest first.
typedef ConstellationActivityAnswer = ({
  DateTime asOf,
  List<ConstellationActivityEvent> events,
});

/// An answer tied to the monotonic clock, so server time can be told without
/// the device wall clock.
@immutable
final class ConstellationActivity {
  const ConstellationActivity({
    required this.asOf,
    required this.sentAt,
    required this.events,
  });

  /// Server clock of the answer (UTC).
  final DateTime asOf;

  /// Elapsed clock reading when the request was sent.
  final Duration sentAt;

  final List<ConstellationActivityEvent> events;

  /// Server time at the elapsed clock reading [elapsed]. Counting from the
  /// sending, it can only run ahead of the true server time.
  DateTime serverTimeAt(Duration elapsed) => asOf.add(elapsed - sentAt);
}
