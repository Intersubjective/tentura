import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/sliding_window_rate_limiter.dart';
import 'package:tentura_server/domain/port/constellation_activity_port.dart';

import '_use_case_base.dart';

/// The Field activity read. What counts and who may see it is the port's
/// decision; this case limits how often a viewer may ask.
@Singleton(order: 2)
final class ConstellationActivityCase extends UseCaseBase {
  ConstellationActivityCase(
    this._port, {
    required super.env,
    required super.logger,
  });

  final ConstellationActivityPort _port;

  final _liveReads = _limiterOf(ConstellationActivityWindow.live);

  final _replayReads = _limiterOf(ConstellationActivityWindow.replay);

  static SlidingWindowRateLimiter _limiterOf(
    ConstellationActivityWindow window,
  ) => SlidingWindowRateLimiter(
    max: window.maxReads,
    window: window.readPeriod,
  );

  /// The activity of [window] on [beaconIds] for [viewerId], and the server
  /// time of the read. No ids, or `FIELD_ACTIVITY_ENABLED` off, answer no
  /// events without a port call or a rate-limit charge; past the viewer's limit for [window] throws
  /// [RateLimitedException].
  Future<({DateTime asOf, List<ConstellationActivityEvent> events})>
  activityOn({
    required String viewerId,
    required Set<String> beaconIds,
    required ConstellationActivityWindow window,
  }) async {
    final asOf = clock.now().toUtc();
    if (beaconIds.isEmpty || !env.fieldActivityEnabled) {
      return (asOf: asOf, events: const <ConstellationActivityEvent>[]);
    }
    final reads = switch (window) {
      ConstellationActivityWindow.live => _liveReads,
      ConstellationActivityWindow.replay => _replayReads,
    };
    if (!reads.tryAcquire(viewerId)) {
      throw const RateLimitedException();
    }
    return (
      asOf: asOf,
      events: await _port.activityOn(
        viewerId: viewerId,
        context: kConstellationContext,
        beaconIds: beaconIds,
        window: window,
      ),
    );
  }
}
