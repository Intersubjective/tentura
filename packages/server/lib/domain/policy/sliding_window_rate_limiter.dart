import 'package:clock/clock.dart';

/// Per-user sliding-window throttle (in-memory, per process).
final class SlidingWindowRateLimiter {
  SlidingWindowRateLimiter({required this.max, required this.window});

  final int max;

  final Duration window;

  final _hits = <String, List<DateTime>>{};

  /// How many users still have a hit inside the window.
  int get trackedUsers => _hits.length;

  /// Records a hit of [userId]; false when [max] hits already fall inside
  /// [window].
  bool tryAcquire(String userId) {
    final now = clock.now();
    _hits.removeWhere(
      (_, times) => times.every((t) => now.difference(t) >= window),
    );
    final hits = _hits.putIfAbsent(userId, () => [])
      ..removeWhere((t) => now.difference(t) >= window);
    if (hits.length >= max) return false;
    hits.add(now);
    return true;
  }
}
