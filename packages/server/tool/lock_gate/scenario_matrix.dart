import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/postgres_observation.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/env.dart';

import '../../test/support/ledger_pair_checkpoint.dart';
import '../../test/support/mocks/barrier_lock_step_hook.dart';
import '../../test/support/session_database_di_harness.dart';
import 'collision_fixture.dart';
import 'path_table.dart';
import 'scenario_actions.dart';
import 'scenario_registry.dart';

const _voteCounterSetting = 'tentura.lock_gate_vote_counter';
const _erasureAnchorSetting = 'tentura.lock_gate_erasure_anchor';

Future<void> _installVoteCounterCheckpoint(Connection db) async {
  const counterUpdate = 'RETURNING counter INTO NEW.ticker;';
  final definition = (await db.execute(
    "SELECT pg_get_functiondef('public.vote_user_before_insert()'::regprocedure)",
  )).single.single;
  if (definition is! String || !definition.contains(counterUpdate)) {
    throw StateError('Cannot locate the vote subject counter update');
  }
  // Only the disposable fixture is instrumented. The setting opts in the
  // vote caller without pausing any reciprocal votes written by signup.
  await db.execute(
    definition.replaceFirst(counterUpdate, '''
$counterUpdate
  IF current_setting('$_voteCounterSetting', true) = 'on' THEN
    $waitAtSqlCheckpoint
  END IF;
'''),
  );
}

Future<void> _installErasureAnchorCheckpoint(Connection db) async {
  const branch =
      '-- A Request or account was deleted (FK SET NULL): keep the placement.';
  final definition = (await db.execute(
    "SELECT pg_get_functiondef('public.bump_constellation_anchor_revision()'::regprocedure)",
  )).single.single;
  if (definition is! String || !definition.contains(branch)) {
    throw StateError('Cannot locate the anchor SET NULL trigger branch');
  }
  await db.execute(
    definition.replaceFirst(branch, '''
$branch
    IF current_setting('$_erasureAnchorSetting', true) = 'on'
       AND OLD.person_id IS NOT NULL AND NEW.person_id IS NULL THEN
      $waitAtSqlCheckpoint
    END IF;
'''),
  );
}

Future<void> main(List<String> args) async {
  try {
    final selected = args.isEmpty ? null : scenarios[args.first];
    if (args.isNotEmpty && selected == null) {
      throw FormatException('Unknown scenario "${args.first}"');
    }
    await _runScenarioMatrix(
      selected: selected,
      pauseBeforeRun: args.length > 1,
    );
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
  }
}

Future<void> _runScenarioMatrix({
  required bool pauseBeforeRun,
  Scenario? selected,
}) async {
  final store = await CollisionFixtureStore.open();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  try {
    await store.withDatabase(
      run: (fixture) async {
        if (selected case final scenario?) {
          await _runSingle(fixture, scenario, pauseBeforeRun);
          return;
        }

        final reports = <Map<String, Object>>[];
        for (final scenario in scenarios.values) {
          reports.add(
            await store.withDatabase(
              template: fixture,
              run: (database) => _inFixture(
                database,
                scenario,
                (db, first, second) => _interleave(db, scenario, first, second),
              ),
            ),
          );
        }
        _writeReport(reports);
      },
    );
  } finally {
    await store.close();
  }
}

void _writeReport(List<Map<String, Object>> rows) =>
    stdout.writeln(jsonEncode({'scenarios': rows}));

Future<void> _runSingle(String database, Scenario scenario, bool pause) async {
  final lines = pause
      ? StreamIterator(
          stdin.transform(utf8.decoder).transform(const LineSplitter()),
        )
      : null;
  try {
    await _inFixture(database, scenario, (db, first, second) async {
      if (lines != null) {
        stdout.writeln(jsonEncode({'database': database}));
        await stdout.flush();
        if (!await lines.moveNext() || lines.current != 'run') {
          throw const FormatException(
            'Expected run to resume matrix execution',
          );
        }
      }
      _writeReport([await _interleave(db, scenario, first, second)]);
      await stdout.flush();
      if (lines != null) {
        while (await lines.moveNext()) {
          // The caller can inspect the committed state until it closes stdin.
        }
      }
    });
  } finally {
    await lines?.cancel();
  }
}

Future<T> _inFixture<T>(
  String database,
  Scenario scenario,
  Future<T> Function(Connection, ScenarioAction, ScenarioAction) run,
) async {
  final db = await CollisionFixtureStore.connect(database);
  final endpoint = CollisionFixtureStore.endpoint(database);
  final env = Env(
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
  );
  try {
    getIt.registerSingleton<LockStepHook>(const _ScenarioHook());
    await configureSessionDatabaseTestGraph(env);
    final (first, second) = await prepareActions(db, scenario).onError<Object>(
      (error, stack) => Error.throwWithStackTrace(
        StateError('Preparing ${scenarioName(scenario)}: $error'),
        stack,
      ),
    );
    return await run(db, first, second);
  } on TimeoutException catch (error, stack) {
    Error.throwWithStackTrace(
      TimeoutException(
        '${scenarioName(scenario)}: ${error.message}',
        error.duration,
      ),
      stack,
    );
  } finally {
    try {
      await getIt.reset();
    } finally {
      await db.close();
    }
  }
}

Future<Map<String, Object>> _interleave(
  Connection db,
  Scenario scenario,
  ScenarioAction first,
  ScenarioAction second,
) async {
  if (isImportAnchor(scenario)) {
    return _interleaveImportAnchor(db, scenario, first, second);
  }
  if (isInviteLedger(scenario)) {
    return _interleaveInviteLedger(db, scenario, first, second);
  }

  final recipientErasureDelivery = isRecipientErasureDelivery(scenario);
  final a = _Caller(
    scenario.first,
    // Let erasure reach the user row before starting delivery in this order.
    pausePoint:
        recipientErasureDelivery && scenario.first.path == 'account erasure'
        ? LockStepHook.erasureAfterUserDeleteLock
        : null,
  );
  // In these replays, let the second caller pass its checkpoint so the
  // first caller stays paused until the second hits its PostgreSQL lock wait.
  final b = _Caller(
    scenario.second,
    pauseAtCheckpoint:
        !recipientErasureDelivery &&
        !(isTagRestoreErasure(scenario) &&
            scenario.first.checkpoint ==
                LockStepHook.erasureAfterUserDeleteLock) &&
        !(isErasureAnchor(scenario) &&
            scenario.first.checkpoint ==
                LockStepHook.erasureAnchorBeforeCursor),
  );
  final sqlPoints = [
    for (final side in [a.side, b.side]) ?sqlCheckpoint(side),
  ];
  if (sqlPoints.contains(votesAfterSubjectCounter)) {
    await _installVoteCounterCheckpoint(db);
  }
  if (sqlPoints.contains(LockStepHook.erasureAnchorBeforeCursor)) {
    await _installErasureAnchorCheckpoint(db);
  }
  final sqlGate =
      sqlPoints.any(
        (point) =>
            point != votesAfterSubjectCounter &&
            point != LockStepHook.erasureAnchorBeforeCursor,
      )
      ? await armLedgerPairCheckpoint(
          db,
          deliveryEngagementPoint:
              sqlPoints.contains(deliveryEngagementAfterPair)
              ? deliveryEngagementAfterPair
              : null,
        )
      : sqlPoints.isNotEmpty
      ? await holdSqlCheckpoint(db)
      : null;
  final firstResult = a.run(first);
  Future<Map<String, Object>>? secondResult;
  var secondBlocked = false;
  final budget = Stopwatch()..start();
  const limit = Duration(seconds: 9);
  try {
    await (sqlCheckpoint(a.side) != null
            ? _waitForStop(db, a, sqlGate: sqlGate)
            : Future.any<void>([a.reached, firstResult]))
        .timeout(limit);
    final started = b.run(second);
    secondResult = started;
    await _waitForStop(
      db,
      b,
      // These replays need both callers to reach their checkpoints before
      // the coordinator opens the gate.
      first:
          isBlockLedger(scenario) ||
              isLedgerBatchVsSingle(scenario) ||
              isInviteUnmergeLedger(scenario) ||
              isDeliveryEngagementVote(scenario) ||
              isSignupEngagementVote(scenario)
          ? null
          : a,
      sqlGate: sqlGate,
    ).timeout(limit - budget.elapsed);
    secondBlocked = !a.completed && !b.stopped;
    if (isOwnerErasureManualLink(scenario) && b.stopped && !b.completed) {
      // If both callers reached their checkpoints, resume the second until
      // it actually waits on the first. Releasing both together could let
      // either finish before the lock cycle is exercised.
      b.release();
      await _waitForStop(db, b, first: a).timeout(limit - budget.elapsed);
    }
    if (isErasureAnchor(scenario) &&
        a.side.checkpoint == LockStepHook.anchorAfterCursor) {
      final erasureAtTrigger = b.stopped;
      a.release();
      if (erasureAtTrigger) {
        // With the old order, the FK action already owns the anchor row.
        // Confirm the batch is waiting for it before releasing the trigger.
        await _waitForStop(db, a, first: b).timeout(limit - budget.elapsed);
      } else {
        // Erasure waited upstream. Keep the SQL gate armed until the FK
        // action actually owns the anchor row and visits the checkpoint.
        await _waitForStop(
          db,
          b,
          sqlGate: sqlGate,
        ).timeout(limit - budget.elapsed);
      }
    }
  } finally {
    a.release();
    b.release();
    if (sqlGate != null) {
      await releaseSqlCheckpoint(db);
    }
    if (secondResult == null) await firstResult;
  }

  final results = await Future.wait([firstResult, secondResult]).timeout(
    limit - budget.elapsed,
  );
  if (recipientErasureDelivery && !secondBlocked) {
    throw StateError('Expected the second caller to block on the first');
  }
  return {
    'name': scenarioName(scenario),
    'first': results[0],
    'second': results[1],
  };
}

Future<Map<String, Object>> _interleaveInviteLedger(
  Connection db,
  Scenario scenario,
  ScenarioAction first,
  ScenarioAction second,
) async {
  final acceptFirst = scenario.first.path == 'invite accept';
  final accept = _Caller(acceptFirst ? scenario.first : scenario.second);
  final ledger = _Caller(
    acceptFirst ? scenario.second : scenario.first,
    pauseAtCheckpoint: false,
  );
  final allowSecondWrite = Completer<bool>();
  final firstWrite = Completer<void>();
  final watch = Stopwatch()..start();
  Future<void> wait(Future<void> event) =>
      event.timeout(const Duration(seconds: 9) - watch.elapsed);

  Future<Map<String, Object>> runLedger() => ledger.run(() async {
    final write = acceptFirst ? second : first;
    await write();
    firstWrite.complete();
    if (await allowSecondWrite.future) await write();
  });

  var gate = await armLedgerPairCheckpoint(db);
  var gateHeld = true;
  Future<void> releaseGate() async {
    await releaseSqlCheckpoint(db);
    gateHeld = false;
  }

  Future<Map<String, Object>>? acceptResult;
  Future<Map<String, Object>>? ledgerResult;
  try {
    if (acceptFirst) {
      acceptResult = accept.run(first);
      await wait(Future.any<void>([accept.reached, acceptResult]));
      ledgerResult = runLedger();
      await wait(_waitForStop(db, ledger, sqlGate: gate));
    } else {
      ledgerResult = runLedger();
      await wait(_waitForStop(db, ledger, sqlGate: gate));
      acceptResult = accept.run(second);
      await wait(Future.any<void>([accept.reached, acceptResult]));
    }

    // Both operations have reached their checkpoints. Ledger projection
    // must finish even while acceptance still holds the generation row.
    await releaseGate();
    await wait(Future.any<void>([firstWrite.future, ledgerResult]));

    accept.resumeAndRearm();
    await wait(Future.any<void>([accept.reached, acceptResult]));
    // A replay without an injected failure has no second accept attempt.
    // When acceptance retries, repeat the overlap before it projects again.
    if (!accept.completed) {
      gate = await holdSqlCheckpoint(db);
      gateHeld = true;
    }
    allowSecondWrite.complete(true);
    if (gateHeld) {
      await wait(_waitForStop(db, ledger, sqlGate: gate));
      await releaseGate();
    }
    await wait(ledgerResult);
  } finally {
    if (!allowSecondWrite.isCompleted) allowSecondWrite.complete(false);
    accept.release();
    if (gateHeld) await releaseGate();
    await wait(
      Future.wait([
        ?acceptResult,
        ?ledgerResult,
      ]),
    );
  }
  final accepted = await acceptResult;
  final recorded = await ledgerResult;
  return {
    'name': scenarioName(scenario),
    'first': acceptFirst ? accepted : recorded,
    'second': acceptFirst ? recorded : accepted,
  };
}

Future<Map<String, Object>> _interleaveImportAnchor(
  Connection db,
  Scenario scenario,
  ScenarioAction first,
  ScenarioAction second,
) async {
  final importFirst = scenario.first.path == 'import';
  final a = _Caller(scenario.first);
  final b = _Caller(scenario.second);
  final importer = importFirst ? a : b;
  final anchor = importFirst ? b : a;
  final budget = Stopwatch()..start();
  const limit = Duration(seconds: 9);
  Future<void> wait(Future<void> event) =>
      event.timeout(limit - budget.elapsed);

  final firstResult = a.run(first);
  Future<Map<String, Object>>? secondResult;
  try {
    await wait(Future.any<void>([a.reached, firstResult]));
    final started = b.run(second);
    secondResult = started;
    final importResult = importFirst ? firstResult : started;
    final anchorResult = importFirst ? started : firstResult;

    while (!anchor.completed && !importer.completed) {
      await wait(Future.any<void>([importer.reached, importResult]));
      await wait(Future.any<void>([anchor.reached, anchorResult]));
      if (anchor.completed || importer.completed) break;

      anchor.resumeAndRearm();
      // Keep the chunk paused until PostgreSQL confirms the anchor has
      // actually started waiting for its lock.
      await wait(_waitForStop(db, anchor, first: importer));
      importer.resumeAndRearm();
    }
  } finally {
    a.release();
    b.release();
    if (secondResult == null) await firstResult;
  }

  final results = await Future.wait([firstResult, secondResult]).timeout(
    limit - budget.elapsed,
  );
  return {
    'name': scenarioName(scenario),
    'first': results[0],
    'second': results[1],
  };
}

Future<void> _waitForStop(
  Connection db,
  _Caller caller, {
  _Caller? first,
  int? sqlGate,
}) async {
  while (!caller.stopped) {
    final otherPid = first?.backend;
    final pid = caller.backend;
    if (first != null && first.stopped && otherPid == null) return;
    if (pid != null) {
      final result = await db.execute(
        Sql.named('''
SELECT pg_blocking_pids(pid) FROM pg_stat_activity
WHERE datname = current_database() AND pid = @pid::int
'''),
        parameters: {'pid': pid},
      );
      final blockers = result.singleOrNull?.single;
      if (blockers is List<Object?>) {
        final point = sqlCheckpoint(caller.side);
        if (point != null && blockers.contains(sqlGate)) {
          unawaited(caller.visit(point));
          return;
        }
        if (blockers.contains(int.tryParse(otherPid ?? ''))) return;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

final class _ScenarioHook implements LockStepHook {
  const _ScenarioHook();

  @override
  Future<void> pause(String point) async {
    final caller = PostgresObservation.current;
    if (caller is! _Caller) return;
    await caller.visit(point);
    if (point == LockStepHook.deliveryAfterPostLock &&
        caller.side.checkpoint == deliveryEngagementAfterPair) {
      await getIt<TenturaDb>().customStatement(
        "SET LOCAL $ledgerPairCheckpointSetting = '$deliveryEngagementAfterPair'",
      );
    }
  }
}

enum _Outcome {
  success('success'),
  retried('retried'),
  error('user-visible error'),
  lockTimeout('lock timeout');

  const _Outcome(this.label);
  final String label;
}

final class _Caller implements PostgresObservation {
  _Caller(this.side, {this.pauseAtCheckpoint = true, String? pausePoint})
    : _pausePoint = pausePoint ?? side.checkpoint {
    if (_dartCheckpoint case final point?) {
      _barrier.arm(point);
    }
  }

  final ScenarioSide side;
  final bool pauseAtCheckpoint;
  final String? _pausePoint;
  String? get _dartCheckpoint =>
      pauseAtCheckpoint && sqlCheckpoint(side) == null ? _pausePoint : null;
  final _barrier = BarrierLockStepHook();
  final _start = Completer<void>();
  final _continue = Completer<void>();
  final _points = <String>{};
  final _transactions = <Object, List<({bool committed, String? sqlstate})>>{};
  bool _completed = false;
  bool _reached = false;
  String? backend;

  Future<void> get reached => switch (_pausePoint) {
    final point? => _barrier.waitUntilReached(point),
    null => _start.future,
  };

  bool get completed => _completed;
  bool get stopped => completed || _reached;

  Future<void> visit(String point) async {
    _points.add(point);
    if (pauseAtCheckpoint && !_continue.isCompleted && point == _pausePoint) {
      _reached = true;
    }
    await _barrier.pause(point);
  }

  @override
  void acquiredBackend(String? pid) => backend = pid;

  @override
  Future<void> transactionStarted() async {
    final setting = switch (side.checkpoint) {
      votesAfterSubjectCounter => _voteCounterSetting,
      LockStepHook.erasureAnchorBeforeCursor => _erasureAnchorSetting,
      _ => null,
    };
    if (setting != null) {
      await getIt<TenturaDb>().customStatement("SET LOCAL $setting = 'on'");
    }
    if (side.checkpoint != null || _start.isCompleted) return;
    _reached = true;
    _start.complete();
    await _continue.future;
  }

  @override
  void transactionEnded(Object? retryGroup, Object? error) {
    _transactions.putIfAbsent(retryGroup ?? Object(), () => []).add((
      committed: error == null,
      sqlstate: switch (error) {
        ServerException(:final code) => code,
        _ => null,
      },
    ));
  }

  void resumeAndRearm() {
    final point = side.checkpoint;
    if (point == null) throw StateError('A repeating checkpoint is required');
    _barrier
      ..release(point)
      ..arm(point);
    _reached = false;
  }

  void release() {
    if (_continue.isCompleted) return;
    _reached = false;
    if (_dartCheckpoint case final point?) {
      _barrier.release(point);
    }
    _continue.complete();
  }

  Future<Map<String, Object>> run(ScenarioAction action) async {
    Object? error;
    try {
      await PostgresObservation.run(this, action);
    } on Object catch (failure) {
      error = failure;
    } finally {
      _completed = true;
    }
    final sqlstate = switch (error) {
      ServerException(:final code) => code,
      _ => null,
    };
    final retried = _transactions.values.any(
      (attempts) =>
          attempts.last.committed &&
          attempts.any(
            (attempt) =>
                attempt.sqlstate == '40001' || attempt.sqlstate == '40P01',
          ),
    );
    final outcome = switch ((error, sqlstate, retried)) {
      (_, '55P03', _) => _Outcome.lockTimeout,
      (final Object _, _, _) => _Outcome.error,
      (null, _, true) => _Outcome.retried,
      _ => _Outcome.success,
    };
    return {
      ...describeSide(side),
      'outcome': outcome.label,
      'call': {
        'completion': error == null ? 'returned' : 'threw',
        'sqlstate': sqlstate,
        'points': _points.toList(),
        'transactions': [
          for (final attempts in _transactions.values)
            [
              for (final attempt in attempts)
                {
                  'result': attempt.committed ? 'committed' : 'rolled back',
                  'sqlstate': attempt.sqlstate,
                },
            ],
        ],
      },
    };
  }
}
