import 'package:injectable/injectable.dart';

import 'package:tentura/domain/port/elapsed_clock_port.dart';

import '../entity/constellation_activity.dart';
import '../port/constellation_activity_port.dart';

@lazySingleton
final class ConstellationActivityCase {
  ConstellationActivityCase(this._port, this._clock);

  final ConstellationActivityPort _port;
  final ElapsedClockPort _clock;

  /// Reads activity on [beaconIds]. With no ids nothing is asked and there is
  /// no answer.
  Future<ConstellationActivity?> fetch({
    required List<String> beaconIds,
    required bool replay,
  }) async {
    if (beaconIds.isEmpty) return null;
    final sentAt = _clock.elapsed;
    final answer = await _port.fetchActivity(
      beaconIds: beaconIds,
      replay: replay,
    );
    return ConstellationActivity(
      asOf: answer.asOf,
      sentAt: sentAt,
      events: answer.events,
    );
  }
}
