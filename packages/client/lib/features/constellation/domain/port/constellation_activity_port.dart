import '../entity/constellation_activity.dart';

// ignore: one_member_abstracts -- narrow read boundary, like the field port
abstract interface class ConstellationActivityPort {
  /// Activity on [beaconIds] in the live window, or in the replay window when
  /// [replay] is set.
  Future<ConstellationActivityAnswer> fetchActivity({
    required List<String> beaconIds,
    required bool replay,
  });
}
