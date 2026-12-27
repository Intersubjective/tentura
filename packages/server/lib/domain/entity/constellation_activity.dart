import 'package:meta/meta.dart';

import 'package:tentura_server/consts/constellation_consts.dart';

/// The two fixed windows of the Field activity read. There is no free one.
enum ConstellationActivityWindow {
  live(
    slot: kConstellationActivityLiveSlot,
    span: kConstellationActivityLiveSpan,
  ),
  replay(
    slot: kConstellationActivityReplaySlot,
    span: kConstellationActivityReplaySpan,
  );

  const ConstellationActivityWindow({required this.slot, required this.span});

  /// Length of one time slot; slots are counted from the Unix epoch.
  final Duration slot;

  /// How long ago a slot may have begun.
  final Duration span;
}

/// Somebody did something on a Request or Post. What they did is left out on
/// purpose, and the time is only known by its slot.
@immutable
class ConstellationActivityEvent {
  const ConstellationActivityEvent({
    required this.personId,
    required this.beaconId,
    required this.slot,
  });

  final String personId;
  final String beaconId;

  /// Start of the time slot, in UTC.
  final DateTime slot;
}
