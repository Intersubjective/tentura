import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/oauth_rate_limiter_port.dart';

import '../database/tentura_db.dart';

@LazySingleton(
  as: OAuthRateLimiterPort,
  env: [Environment.dev, Environment.prod],
)
final class OAuthRateLimiter implements OAuthRateLimiterPort {
  const OAuthRateLimiter(this._db);

  final TenturaDb _db;

  static const _cimdInFlight = 'cimd-in-flight';
  static const _maxConcurrentFetches = 4;
  // The guarded fetcher stops after five seconds. The lease also expires if
  // a worker dies before it can release its slot.
  static const _leaseLifetime = Duration(seconds: 30);

  @override
  Future<void> check(OAuthRateBucket bucket, String ip) =>
      _withBucketLock(bucket, ip, (now) => _charge(bucket, ip, now));

  @override
  Future<T> withCimdFetch<T>(String ip, Future<T> Function() fetch) async {
    const bucket = OAuthRateBucket.cimdFetch;
    final lease = await _withBucketLock(bucket, ip, (now) async {
      final activeSince = PgDateTime(now.subtract(_leaseLifetime));
      final active =
          await (_db.select(_db.oAuthRateLimits)
                ..where(
                  (row) =>
                      row.bucket.equals(_cimdInFlight) &
                      row.subjectKey.equals(ip) &
                      row.windowStart.isBiggerThanValue(activeSince),
                )
                ..limit(_maxConcurrentFetches))
              .get();
      if (active.length >= _maxConcurrentFetches) {
        throw const OAuthRateLimitExceeded(Duration(seconds: 1));
      }
      await _charge(bucket, ip, now);
      final started = PgDateTime(now);
      await _db
          .into(_db.oAuthRateLimits)
          .insert(
            OAuthRateLimitsCompanion.insert(
              bucket: _cimdInFlight,
              subjectKey: ip,
              windowStart: started,
              count: 1,
            ),
          );
      return started;
    });

    try {
      return await fetch();
    } finally {
      await (_db.delete(_db.oAuthRateLimits)..where(
            (row) =>
                row.bucket.equals(_cimdInFlight) &
                row.subjectKey.equals(ip) &
                row.windowStart.equals(lease),
          ))
          .go();
    }
  }

  Future<void> _charge(OAuthRateBucket bucket, String ip, DateTime now) async {
    final counters = _db.oAuthRateLimits;
    final activeSince = PgDateTime(now.subtract(bucket.window));
    final current =
        await (_db.select(counters)..where(
              (row) =>
                  row.bucket.equals(bucket.name) &
                  row.subjectKey.equals(ip) &
                  row.windowStart.isBiggerThanValue(activeSince),
            ))
            .getSingleOrNull();

    if (current == null) {
      await _db
          .into(counters)
          .insert(
            OAuthRateLimitsCompanion.insert(
              bucket: bucket.name,
              subjectKey: ip,
              windowStart: PgDateTime(now),
              count: 1,
            ),
          );
      return;
    }
    if (current.count >= bucket.limit) {
      throw OAuthRateLimitExceeded(
        current.windowStart.dateTime.add(bucket.window).difference(now),
      );
    }
    await _db
        .update(counters)
        .replace(current.copyWith(count: current.count + 1));
  }

  // Serializes admission for one bucket and IP across all server isolates.
  Future<T> _withBucketLock<T>(
    OAuthRateBucket bucket,
    String ip,
    Future<T> Function(DateTime now) action,
  ) => _db.withTransaction(() async {
    await _db.customStatement(
      r'SELECT pg_advisory_xact_lock(hashtextextended($1, 0))',
      ['oauth-rate-limit:${bucket.name}:$ip'],
    );
    final clock = await _db
        .customSelect(
          'SELECT (extract(epoch FROM clock_timestamp()) * 1000000)::bigint AS us',
        )
        .getSingle();
    return action(
      DateTime.fromMicrosecondsSinceEpoch(clock.read<int>('us'), isUtc: true),
    );
  });

  @override
  Future<void> pruneExpired() async {
    // All counter windows and leases are at most one hour.
    await _db.customUpdate(
      "DELETE FROM public.oauth_rate_limit WHERE window_start < now() - interval '1 hour'",
      updates: {_db.oAuthRateLimits},
      updateKind: UpdateKind.delete,
    );
  }
}
