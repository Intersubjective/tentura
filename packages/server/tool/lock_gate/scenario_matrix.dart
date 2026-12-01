import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/postgres_observation.dart';
import 'package:tentura_server/data/service/lock_step_hook.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/env.dart';

import '../../test/support/session_database_di_harness.dart';
import 'collision_fixture.dart';
import 'scenario_actions.dart';
import 'scenario_registry.dart';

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
  final a = _Caller(scenario.first);
  final b = _Caller(scenario.second);
  final firstResult = a.run(first);
  Future<Map<String, Object>>? secondResult;
  final budget = Stopwatch()..start();
  const limit = Duration(seconds: 9);
  try {
    await Future.any<void>([a.reached, firstResult]).timeout(limit);
    final started = b.run(second);
    secondResult = started;
    await _waitForSecond(db, a, b).timeout(limit - budget.elapsed);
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

Future<void> _waitForSecond(
  Connection db,
  _Caller first,
  _Caller second,
) async {
  while (!second.stopped) {
    final a = first.backend;
    final b = second.backend;
    if (first.stopped && a == null) return;
    if (a != null && b != null && a != b) {
      final result = await db.execute(
        Sql.named('''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND pid = @second::int
    AND @first::int = ANY(pg_blocking_pids(pid))
)
'''),
        parameters: {'first': a, 'second': b},
      );
      if (result.single.single == true) return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

final class _ScenarioHook implements LockStepHook {
  const _ScenarioHook();

  @override
  Future<void> pause(String point) async {
    final caller = PostgresObservation.current;
    if (caller is _Caller) await caller.visit(point);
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
  _Caller(this.side) {
    if (side.checkpoint case final point?) _barrier.arm(point);
  }

  final ScenarioSide side;
  final _barrier = BarrierLockStepHook();
  final _start = Completer<void>();
  final _continue = Completer<void>();
  final _points = <String>{};
  final _transactions = <Object, List<({bool committed, String? sqlstate})>>{};
  bool _completed = false;
  bool _reached = false;
  String? backend;

  Future<void> get reached => switch (side.checkpoint) {
    final point? => _barrier.waitUntilReached(point),
    null => _start.future,
  };

  bool get stopped => _completed || _reached;

  Future<void> visit(String point) async {
    _points.add(point);
    if (point == side.checkpoint) _reached = true;
    await _barrier.pause(point);
  }

  @override
  void acquiredBackend(String? pid) => backend = pid;

  @override
  Future<void> transactionStarted() async {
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

  void release() {
    if (side.checkpoint case final point?) _barrier.release(point);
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
