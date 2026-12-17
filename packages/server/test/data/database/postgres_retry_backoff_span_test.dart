import 'dart:async';

import 'package:sentry/sentry.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/database/postgres_serialization_retry.dart';

import '../../support/sentry_trace_capture.dart';

const _backoff = 'db.retry.backoff';
const _slept = Duration(milliseconds: 40);

// Fake time: Sentry stamps spans with [_now], and only [_Sleeper.releaseNext]
// moves it, so span durations are exact.
var _now = DateTime.utc(2026);

/// The backoff sleep under the test's control. A sleep completes only when
/// the test releases it, after an asynchronous gap, and the fake clock moves
/// forward by [_slept] at that release, not when the sleep starts. A span
/// finished without awaiting the sleep therefore ends before the clock moves
/// and measures zero.
final class _Sleeper {
  final _pending = <Completer<void>>[];

  /// [_now] at each release, in order.
  final releasedAt = <DateTime>[];

  Future<void> sleep(Duration _) {
    final gate = Completer<void>();
    _pending.add(gate);
    return gate.future;
  }

  Future<void> releaseNext() async {
    for (var turn = 0; _pending.isEmpty; turn++) {
      if (turn > 100) fail('no backoff sleep started');
      await Future<void>.delayed(Duration.zero);
    }
    // Asynchronous barrier: whatever the retry loop does without awaiting
    // the sleep happens before the clock moves.
    await Future<void>.delayed(Duration.zero);
    _now = _now.add(_slept);
    releasedAt.add(_now);
    _pending.removeAt(0).complete();
  }
}

void main() {
  final capture = SentryTraceCapture(clock: () => _now);

  setUp(capture.start);
  tearDown(capture.stop);

  group('Bounded retry backoff span', () {
    test('each sleep between attempts is its own span covering the time '
        'actually slept', () async {
      final request = capture.beginRequest();
      final sleeper = _Sleeper();
      var calls = 0;

      final result = withPostgresBoundedRetry(
        () async {
          if (++calls < 3) {
            throw const PostgresSnapshotUnavailableException('retry me');
          }
          return 'done';
        },
        sleep: sleeper.sleep,
      );
      await sleeper.releaseNext();
      await sleeper.releaseNext();

      expect(await result, 'done');
      final sent = await capture.finish(request);
      final spans = sent.spansWithOperation(_backoff)
        ..sort((a, b) => a.startTimestamp.compareTo(b.startTimestamp));
      expect(spans, hasLength(2));
      for (final (index, span) in spans.indexed) {
        expect(span.context.parentSpanId, request.context.spanId);
        expect(span.status, const SpanStatus.ok());
        expect(
          span.endTimestamp,
          sleeper.releasedAt[index],
          reason: 'the span stays open until its sleep is released',
        );
        expect(
          span.elapsed,
          _slept,
          reason: 'backoff time must be visible apart from SQL time',
        );
      }
    });

    test(
      'an attempt that succeeds first time records no backoff span',
      () async {
        final request = capture.beginRequest();

        await withPostgresBoundedRetry(() async => 1, sleep: (_) async {});

        final sent = await capture.finish(request);
        expect(sent.spansWithOperation(_backoff), isEmpty);
      },
    );

    test('a retry loop outside any Sentry transaction still retries', () async {
      expect(Sentry.getSpan(), isNull);
      var calls = 0;
      final result = await withPostgresBoundedRetry(
        () async {
          if (++calls < 2) {
            throw const PostgresSnapshotUnavailableException('retry me');
          }
          return calls;
        },
        sleep: (_) async {},
      );
      expect(result, 2);
    });
  });
}
