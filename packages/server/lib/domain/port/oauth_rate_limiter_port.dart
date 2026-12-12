enum OAuthRateBucket {
  authorize(30, Duration(minutes: 1)),
  token(60, Duration(minutes: 1)),
  register(10, Duration(hours: 1)),
  cimdFetch(20, Duration(minutes: 1));

  const OAuthRateBucket(this.limit, this.window);

  final int limit;
  final Duration window;
}

final class OAuthRateLimitExceeded implements Exception {
  const OAuthRateLimitExceeded(this.retryAfter);

  final Duration retryAfter;
}

abstract interface class OAuthRateLimiterPort {
  Future<void> check(OAuthRateBucket bucket, String ip);

  Future<T> withCimdFetch<T>(String ip, Future<T> Function() fetch);

  Future<void> pruneExpired();
}
