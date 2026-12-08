@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:test/test.dart';

import '../../support/pg_wait.dart';
import 'agent_budget_pg_fixture.dart';

Future<void> main() => AgentBudgetPgFixture.register('concurrency', (fixture) {
  test(
    'concurrent 120-recipient forwards share a 200-unit grant budget',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final results = await _overlappingForwards(harness, grant);

      expect(
        results.where((result) => result['isError'] == true),
        hasLength(1),
        reason: 'Only one forward fits in the daily budget: $results',
      );
      expectRateLimited(
        results.singleWhere((result) => result['isError'] == true),
        equals(43200),
      );
      expectPerformed(
        results.singleWhere((result) => result['isError'] != true),
        120,
      );
      expect(await harness.effects(shareTool), 120);
      expect(await harness.usage(grant), {'2026-01-15': 120});
    },
  );
}, connections: 4);

Future<List<Map<String, Object?>>> _overlappingForwards(
  AgentBudgetPgFixture harness,
  BudgetGrant grant,
) async {
  Future<List<Map<String, Object?>>> start() => Future.wait([
    harness.share(grant, 120),
    harness.share(grant, 120, offset: 120),
  ]);

  if (!await harness.hasBudgetStorage()) {
    // On the red baseline there is no reservation table to hold. Keep both
    // requests open at the effect boundary to demonstrate the overspend.
    final bothReachedEffect = Completer<void>();
    var arrivals = 0;
    harness.beforeShare = () {
      if (++arrivals == 2) bothReachedEffect.complete();
      return bothReachedEffect.future.timeout(kStableStateWait);
    };
    return start();
  }

  late Future<List<Map<String, Object?>>> pending;
  var started = false;
  try {
    await harness.holdBudgetStorage((transaction) async {
      // Join both responses after the lock is released, even on failure.
      pending = start()..ignore();
      started = true;
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < kStableStateWait) {
        await transaction.execute('SELECT pg_stat_clear_snapshot()');
        // A reservation that already holds the grant's row lock can make
        // the other reservation wait indirectly behind our table lock.
        final waiting = await transaction.execute('''
WITH RECURSIVE blocked(pid) AS (
  SELECT pg_backend_pid()
  UNION
  SELECT activity.pid
  FROM pg_stat_activity AS activity
  JOIN blocked ON blocked.pid = ANY(pg_blocking_pids(activity.pid))
  WHERE activity.datname = current_database()
    AND activity.wait_event_type = 'Lock'
)
SELECT count(*) - 1 FROM blocked
''');
        if (waiting.single.single == 2) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      fail('Both reservations must reach PostgreSQL before the table unlocks');
    });
  } on Object {
    if (started) await pending;
    rethrow;
  }
  return pending;
}
