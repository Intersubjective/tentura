import 'package:tentura_server/domain/entity/constellation_activity.dart';

/// Who was active where on the viewer's Field.
// ignore: one_member_abstracts -- narrow read boundary, like the field port
abstract interface class ConstellationActivityPort {
  /// The activity in [window] on those of [beaconIds] that count for
  /// [viewerId]: on their Field, not muted and readable. Every kind of event
  /// follows its own read rule, and every person is the viewer or in their
  /// symmetric visible set in [context], with no block either way.
  ///
  /// One event per person, object and slot, newest slot first, at most
  /// `kConstellationActivityEventCap`. Ids without an answer (unknown,
  /// unreadable, quiet) are not told apart.
  Future<List<ConstellationActivityEvent>> activityOn({
    required String viewerId,
    required String context,
    required Set<String> beaconIds,
    required ConstellationActivityWindow window,
  });
}
