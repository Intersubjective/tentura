import 'package:meta/meta.dart';

import 'package:tentura_server/consts/constellation_consts.dart';

/// The two fixed windows of the Field activity read. There is no free one.
enum ConstellationActivityWindow {
  live(
    slot: kConstellationActivityLiveSlot,
    span: kConstellationActivityLiveSpan,
    maxReads: kConstellationActivityLiveReads,
    readPeriod: kConstellationActivityLiveReadPeriod,
  ),
  replay(
    slot: kConstellationActivityReplaySlot,
    span: kConstellationActivityReplaySpan,
    maxReads: kConstellationActivityReplayReads,
    readPeriod: kConstellationActivityReplayReadPeriod,
  );

  const ConstellationActivityWindow({
    required this.slot,
    required this.span,
    required this.maxReads,
    required this.readPeriod,
  });

  /// Length of one time slot; slots are counted from the Unix epoch.
  final Duration slot;

  /// How long ago a slot may have begun.
  final Duration span;

  /// Most reads one viewer may make within [readPeriod].
  final int maxReads;

  final Duration readPeriod;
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
