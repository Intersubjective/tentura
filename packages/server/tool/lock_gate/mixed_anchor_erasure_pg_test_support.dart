import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/postgres_observation.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    show driftRuntimeOptions;
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';
import 'package:test/test.dart';

import '../../test/support/session_database_di_harness.dart';
import 'collision_fixture.dart';

const _position = ConstellationAnchorPosition(
  xUnits: 9.5,
  yUnits: 18.75,
  coordinateSpaceVersion: 1,
);

void mixedAnchorErasureTests() {
  group('Pinning a Request while unpinning its author during erasure', () {
    for (final batchFirst in [true, false]) {
      test(
        'completes both calls with ${batchFirst ? 'the batch' : 'erasure'} first',
        () async {
          final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
          driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
          addTearDown(() {
            driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous;
          });
          final store = await CollisionFixtureStore.open();
          addTearDown(store.close);
          await store.withDatabase(
            measureLocks: true,
            run: (database) =>
                _checkMixedBatch(database, batchFirst: batchFirst),
          );
        },
      );
    }
  });
}

Future<void> _checkMixedBatch(
  String database, {
  required bool batchFirst,
}) async {
  final endpoint = CollisionFixtureStore.endpoint(database);
  final db = await CollisionFixtureStore.connect(database);
  try {
    await db.execute('CREATE EXTENSION pgrowlocks');
    final viewer = await _userId(db, 'Blair');
    final author = await _userId(db, 'Casey');
    final request = generateId('B');
    final personTarget = ConstellationAnchorTarget.person(author);
    final requestTarget = ConstellationAnchorTarget.beacon(request);
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@request, @author, 'A published Request', '', 0, now())
'''),
      parameters: {'request': request, 'author': author},
    );
    final deadlocksBefore = await _deadlockCount(db);
    final batch = _Caller(LockStepHook.anchorAfterCursor);
    // The active Request is in the initial owned list for this small account.
    // The coordinator verifies the row lock at this pause before using it.
    final erasure = _Caller(LockStepHook.erasureAfterHierarchy);
    late final ({AnchorApplyBatchResult? value, Object? error}) batchResult;
    late final ({bool? value, Object? error}) erasureResult;
    try {
      getIt.registerSingleton<LockStepHook>(const _ConcurrentHook());
      await configureSessionDatabaseTestGraph(
        Env(
          environment: 'dev',
          serverUri: Uri.parse('http://127.0.0.1:2080'),
          publicOrigin: 'http://127.0.0.1:2080',
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          workersCount: 1,
          pgHost: endpoint.host,
          pgPort: endpoint.port,
          pgDatabase: database,
          pgUsername: endpoint.username,
          pgPassword: endpoint.password,
          maxConnectionCount: 4,
          constellationDbMaxConcurrent: 4,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      final anchors = getIt<ConstellationAnchorCase>();
      final seeded = await anchors.apply(
        viewerId: viewer,
        ops: [
          AnchorApplyOp(
            clientOpId: 'initial-person-pin',
            kind: AnchorOpKind.upsert,
            target: personTarget,
            position: _position,
          ),
        ],
      );
      expect(seeded.results.single.status, AnchorOpStatus.ok);
      expect(await _livePersonPins(db, viewer, author), 1);
      final eraseAccount = getIt<AccountErasureCase>();
      final budget = Stopwatch()..start();
      const limit = Duration(seconds: 9);
      Duration remaining() => limit - budget.elapsed;

      final calls = <Future<void>>[];
      void startBatch() => calls.add(
        batch.run(() async {
          batchResult = await _capture(
            () => anchors.apply(
              viewerId: viewer,
              ops: [
                AnchorApplyOp(
                  clientOpId: 'pin-request',
                  kind: AnchorOpKind.upsert,
                  target: requestTarget,
                  position: _position,
                ),
                AnchorApplyOp(
                  clientOpId: 'unpin-author',
                  kind: AnchorOpKind.delete,
                  target: personTarget,
                ),
              ],
            ),
          );
        }),
      );
      void startErasure() => calls.add(
        erasure.run(() async {
          erasureResult = await _capture(
            () => eraseAccount.deleteById(id: author),
          );
        }),
      );

      try {
        if (batchFirst) {
          startBatch();
          await batch.reached.future.timeout(remaining());
          await _expectAuthorKeyShare(db, author, batch).timeout(remaining());
          startErasure();
          await _waitForLock(
            db,
            waiter: erasure,
            holder: batch,
            orPaused: true,
          ).timeout(remaining());
          final erasureLockedRequest = erasure.paused;
          if (erasureLockedRequest) {
            await _expectRequestForUpdate(db, request).timeout(remaining());
          }
          batch.release();
          if (erasureLockedRequest) {
            await _waitForLock(
              db,
              waiter: batch,
              holder: erasure,
            ).timeout(remaining());
          }
        } else {
          startErasure();
          await erasure.reached.future.timeout(remaining());
          await _expectRequestForUpdate(db, request).timeout(remaining());
          batch.release();
          startBatch();
          await _waitForLock(
            db,
            waiter: batch,
            holder: erasure,
          ).timeout(remaining());
          if (batch.reached.isCompleted) {
            // A batch that waited upstream on the Request never reached
            // the cursor. A batch that reached it must still hold the author
            // lock while the Request FK waits on erasure.
            await _expectAuthorKeyShare(db, author, batch).timeout(remaining());
          }
        }
      } finally {
        batch.release();
        erasure.release();
        await Future.wait(calls).timeout(remaining());
      }
    } finally {
      // Closing the writer backends flushes their pending database stats.
      await getIt.reset();
    }

    final deadlocksAfter = await _deadlockCount(db);
    expect(
      {
        'batch error': batchResult.error,
        'erasure error': erasureResult.error,
        'deadlock SQLSTATEs': [
          ...batch.sqlStates,
          ...erasure.sqlStates,
        ].where((state) => state == '40P01').toList(),
        'database deadlock delta': deadlocksAfter - deadlocksBefore,
      },
      {
        'batch error': null,
        'erasure error': null,
        'deadlock SQLSTATEs': isEmpty,
        'database deadlock delta': 0,
      },
      reason:
          'Both public calls must complete without a PostgreSQL deadlock, '
          'including deadlocks recovered by a retry.',
    );
    expect(erasureResult.value, isTrue);
    expect(
      await db.execute(
        Sql.named('SELECT id FROM public."user" WHERE id = @author'),
        parameters: {'author': author},
      ),
      isEmpty,
    );
    expect(await _livePersonPins(db, viewer, author), 0);

    final results = batchResult.value!.results;
    expect(results.map((result) => result.clientOpId), [
      'pin-request',
      'unpin-author',
    ]);
    final requestResult = results.first;
    if (batchFirst) {
      expect(requestResult.status, AnchorOpStatus.ok);
      expect(requestResult.anchor?.target, requestTarget);
      expect(requestResult.anchor?.position, _position);
      expect(results.last.status, AnchorOpStatus.ok);
    } else {
      expect(requestResult.status, AnchorOpStatus.rejected);
      expect(requestResult.reason, 'target_not_found');
    }
  } finally {
    await db.close();
  }
}

final _rowLocked = throwsA(
  isA<ServerException>().having((error) => error.code, 'SQLSTATE', '55P03'),
);

Future<void> _expectRequestForUpdate(Connection db, String request) async {
  // Of the row-lock modes, only FOR UPDATE conflicts with FOR KEY SHARE.
  await expectLater(
    db.execute(
      Sql.named(
        'SELECT id FROM public.beacon WHERE id = @request FOR KEY SHARE NOWAIT',
      ),
      parameters: {'request': request},
    ),
    _rowLocked,
    reason:
        'Erasure must hold FOR UPDATE on this Request before the batch proceeds',
  );
}

Future<void> _expectAuthorKeyShare(
  Connection db,
  String author,
  _Caller batch,
) async {
  // Erasure can also hold KEY SHARE through its lifecycle writes. Match
  // the lock to the batch's backend even when both hold it on this row.
  final locks = await db.execute(
    Sql.named('''
SELECT holder.mode
FROM public."user" AS account
JOIN pgrowlocks('public."user"') AS locks ON locks.locked_row = account.ctid
CROSS JOIN LATERAL unnest(locks.pids, locks.modes) AS holder(pid, mode)
WHERE account.id = @author AND holder.pid = @batch::int
'''),
    parameters: {'author': author, 'batch': batch.backend!},
  );
  expect(
    locks.map((row) => row.single),
    [anyOf('For Key Share', 'Key Share')],
    reason: 'The batch backend must hold FOR KEY SHARE on the author',
  );
}

Future<String> _userId(Connection db, String name) async =>
    (await db.execute(
          Sql.named('SELECT id FROM public."user" WHERE display_name = @name'),
          parameters: {'name': name},
        )).single.single!
        as String;

Future<int> _livePersonPins(
  Connection db,
  String viewer,
  String author,
) async =>
    (await db.execute(
          Sql.named('''
SELECT count(*) FROM public.constellation_anchor
WHERE viewer_id = @viewer AND target_kind = 'PERSON' AND target_id = @author
  AND tombstone_at IS NULL
'''),
          parameters: {'viewer': viewer, 'author': author},
        )).single.single!
        as int;

Future<int> _deadlockCount(Connection db) async =>
    (await db.execute('''
SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()
''')).single.single!
        as int;

Future<({T? value, Object? error})> _capture<T>(
  Future<T> Function() call,
) async {
  try {
    return (value: await call(), error: null);
  } on Object catch (error) {
    return (value: null, error: error);
  }
}

Future<void> _waitForLock(
  Connection db, {
  required _Caller waiter,
  required _Caller holder,
  bool orPaused = false,
}) async {
  while (!waiter.completed && !holder.completed) {
    if (orPaused && waiter.paused) return;
    if (waiter.backend case final int pid) {
      final result = await db.execute(
        Sql.named('''
SELECT pg_blocking_pids(pid) FROM pg_stat_activity
WHERE datname = current_database() AND pid = @pid::int
'''),
        parameters: {'pid': pid},
      );
      if (result.singleOrNull?.single case final List<Object?> blockers
          when blockers.contains(holder.backend)) {
        return;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Expected ${waiter.point} to wait for ${holder.point} in PostgreSQL');
}

final class _ConcurrentHook implements LockStepHook {
  const _ConcurrentHook();

  @override
  Future<void> pause(String point) async {
    final caller = PostgresObservation.current;
    if (caller is _Caller &&
        caller.point == point &&
        !caller.reached.isCompleted) {
      caller.reached.complete();
      await caller.resume.future;
    }
  }
}

final class _Caller implements PostgresObservation {
  _Caller(this.point);

  final String point;
  final reached = Completer<void>();
  final resume = Completer<void>();
  final sqlStates = <String>[];
  int? backend;
  bool completed = false;

  bool get paused => reached.isCompleted && !resume.isCompleted;

  void release() {
    if (!resume.isCompleted) resume.complete();
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await PostgresObservation.run(this, action);
    } finally {
      completed = true;
    }
  }

  @override
  void acquiredBackend(String? pid) =>
      backend = pid == null ? null : int.parse(pid);

  @override
  Future<void> transactionStarted() async {}

  @override
  void transactionEnded(Object? retryGroup, Object? error) {
    if (error case ServerException(:final String code)) {
      sqlStates.add(code);
    }
  }
}
