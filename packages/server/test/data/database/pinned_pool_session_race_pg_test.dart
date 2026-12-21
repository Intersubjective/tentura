@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart';

import '../../support/disposable_pg_target.dart';

/// A plain read holds Drift's executor lock while it picks a session. A
/// transaction that pins the only pool connection in between must not leave
/// the read waiting on the pool (it held the lock the transaction needs) until
/// the pool's connect timeout: TENTURA-SERVER-V/W, "Failed to acquire pool
/// lock" on reads during constellation anchor writes.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PINNED_POOL_RACE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_pinned_pool_race',
  );

  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late TenturaDb database;

  setUpAll(() async {
    await target.recreate();
    database = TenturaDb(target.databaseEnv);
  });

  tearDownAll(() async {
    await database.close();
    await target.drop();
  });

  Future<void> afterMicrotasks(int count) async {
    for (var i = 0; i < count; i++) {
      await Future<void>.microtask(() {});
    }
  }

  test(
    'a transaction pinning while a read picks its session does not stall it',
    () async {
      // Sweep the transaction's start across the read's path to the pool so
      // one offset lands between its pin check and its pool request.
      for (var offset = 0; offset < 60; offset++) {
        final read = database.customSelect('SELECT 1 AS one').getSingle();
        final tx = afterMicrotasks(offset).then(
          (_) => database.transaction(
            () => database.customSelect('SELECT 2 AS two').getSingle(),
          ),
        );
        await Future.wait([read, tx]).timeout(
          const Duration(seconds: 3),
          onTimeout: () => fail('read and transaction stalled at $offset'),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('close releases every pool connection it opened', () async {
    final observer = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
    addTearDown(observer.close);
    Future<Set<int>> backends() async {
      final rows = await observer.execute(
        Sql.named(
          'SELECT pid FROM pg_stat_activity '
          'WHERE datname = @db AND pid <> pg_backend_pid()',
        ),
        parameters: {'db': target.databaseName},
      );
      return {for (final row in rows) row.single! as int};
    }

    final others = await backends();
    final db = TenturaDb(target.databaseEnv);
    // Overlapping reads make the pool open a second connection, then a
    // transaction pins one. A pool forced to one connection refuses a second
    // concurrent read as busy, so it gets one read.
    final overlapping = testPoolSizeOverride() == 1 ? 1 : 2;
    await Future.wait([
      for (var i = 0; i < overlapping; i++)
        db.customSelect('SELECT pg_sleep(0.3)').get(),
    ]);
    await db.transaction(() => db.customSelect('SELECT 1').get());
    final opened = (await backends()).difference(others);
    expect(opened, isNotEmpty, reason: 'Setup: the reads opened connections');

    await db.close();
    // A backend leaves pg_stat_activity when its process exits, a moment after
    // the client hangs up, so poll each opened pid until it is gone.
    var left = (await backends()).intersection(opened);
    for (var i = 0; i < 50 && left.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      left = (await backends()).intersection(opened);
    }
    expect(
      left,
      isEmpty,
      reason:
          'close() must release all ${opened.length} connections it opened; '
          '${left.length} stayed open',
    );
  });
}
