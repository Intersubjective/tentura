import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'pg_wait.dart';

/// Start a batch in descending invitation order with the middle row held by
/// an independent connection. While blocked it must own the owner scope and
/// only the smallest invitation, even though that person was requested last.
Future<T> checkInviteBatchLocks<T>(
  Connection writer,
  String owner,
  Future<T> Function(List<String> ids) start, {
  void Function()? onMiddleInviteWait,
}) async {
  final descending = await writer.execute(
    Sql.named(
      'SELECT id, phantom_id FROM public.invitation '
      'WHERE user_id = @owner ORDER BY id DESC',
    ),
    parameters: {'owner': owner},
  );
  expect(descending, hasLength(3));
  final middle = descending[1].first;
  late Future<T> pending;
  await writer.runTx((tx) async {
    await tx.execute(
      Sql.named('SELECT id FROM public.invitation WHERE id = @id FOR UPDATE'),
      parameters: {'id': middle},
    );
    var finished = false;
    pending = start([
      for (final row in descending) row.last! as String,
    ]).whenComplete(() => finished = true)..ignore();
    final timer = Stopwatch()..start();
    while (true) {
      if (finished) fail('Batch returned while locked: ${await pending}');
      final waiting = await tx.execute('''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database()
    AND pg_backend_pid() = ANY(pg_blocking_pids(pid))
)
''');
      if (waiting.single.single == true) {
        onMiddleInviteWait?.call();
        break;
      }
      if (timer.elapsed >= kStableStateWait) {
        fail('Batch did not wait for the middle invitation');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final scope = await tx.execute(
      Sql.named(
        "SELECT pg_try_advisory_xact_lock(hashtextextended('owner_graph:' || @owner, 4242))",
      ),
      parameters: {'owner': owner},
    );
    expect(
      scope.single.single,
      isFalse,
      reason: 'Owner scope must already be held',
    );
    final available = await tx.execute(
      Sql.named('''
SELECT id FROM public.invitation WHERE user_id = @owner AND id <> @middle
FOR UPDATE SKIP LOCKED
'''),
      parameters: {'owner': owner, 'middle': middle},
    );
    expect(
      available.map((row) => row.single),
      [descending.first.first],
      reason: 'Only the highest code is still available while the middle waits',
    );
  });
  return pending.timeout(kCompletionWait);
}
