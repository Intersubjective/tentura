import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/postgres_observation.dart';
import 'package:tentura_server/data/database/postgres_serialization_retry.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/env.dart';

import '../../test/support/session_database_di_harness.dart';
import 'collision_fixture.dart';
import 'soak_actions.dart';
import 'soak_measurements.dart';

enum _Pause { run, checks }

typedef _Options = ({
  int seed,
  Duration duration,
  Set<_Pause> pauses,
  int scaleUsers,
});

_Options _parse(List<String> args) {
  int? seed;
  Duration? duration;
  final pauses = <_Pause>{};
  var scaleUsers = 0;
  for (final argument in args) {
    switch (argument.split('=')) {
      case ['--seed', final value] when seed == null:
        seed = int.tryParse(value);
        if (seed != null) continue;
      case ['--duration', final value] when duration == null:
        final match = RegExp(r'^([0-9]+)(ms|s|m)$').firstMatch(value);
        if (match != null) {
          final amount = int.tryParse(match.group(1) ?? '');
          final unit = switch (match.group(2)) {
            'm' => Duration.microsecondsPerMinute,
            's' => Duration.microsecondsPerSecond,
            _ => Duration.microsecondsPerMillisecond,
          };
          if (amount != null &&
              amount > 0 &&
              amount <= 0x7fffffffffffffff ~/ unit) {
            duration = Duration(microseconds: amount * unit);
            continue;
          }
        }
      case ['--scale-users', final value] when scaleUsers == 0:
        final count = int.tryParse(value);
        if (count != null && count > 0 && count <= 100000) {
          scaleUsers = count;
          continue;
        }
      case ['--pause-before', 'run'] when pauses.add(_Pause.run):
      case ['--pause-before', 'checks'] when pauses.add(_Pause.checks):
        continue;
    }
    throw FormatException('Invalid soak option: $argument');
  }
  return (
    seed: seed ?? Random.secure().nextInt(1 << 32),
    duration: duration ?? const Duration(minutes: 30),
    pauses: pauses,
    scaleUsers: scaleUsers,
  );
}

Future<void> main(List<String> args) async {
  try {
    final options = _parse(args);
    final host = CollisionFixtureStore.endpoint('postgres').host;
    if (host != 'localhost' &&
        InternetAddress.tryParse(host)?.isLoopback != true) {
      throw const FormatException('The soak requires a local PostgreSQL host');
    }
    final store = await CollisionFixtureStore.open();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    try {
      await store.withDatabase(
        measureLocks: true,
        beforeSeed: options.scaleUsers == 0
            ? null
            : (database) => _populateScale(database, options.scaleUsers),
        run: (database) => _soak(database, options),
      );
    } finally {
      await store.close();
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
  }
}

Future<void> _soak(String database, _Options options) async {
  final endpoint = CollisionFixtureStore.endpoint(database);
  final db = await CollisionFixtureStore.connect(database);
  final lines = options.pauses.isEmpty
      ? null
      : StreamIterator(
          stdin.transform(utf8.decoder).transform(const LineSplitter()),
        );

  Future<void> checkpoint(_Pause phase, Map<String, String> payload) async {
    if (lines == null || !options.pauses.contains(phase)) return;
    stdout.writeln(jsonEncode(payload));
    await stdout.flush();
    if (!await lines.moveNext() || lines.current != phase.name) {
      throw FormatException('Expected ${phase.name} to resume the soak');
    }
  }

  try {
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
        maxConnectionCount: 8,
        constellationDbMaxConcurrent: 4,
        printEnv: false,
        isDebugModeOn: false,
      ),
    );
    final actions = await SoakActions.load(db);
    final measurements = await SoakMeasurements.open(db, endpoint.port);
    await checkpoint(_Pause.run, {'database': database});
    final before = await measurements.deadlockCount();
    final since = DateTime.timestamp();
    stderr.writeln(jsonEncode({'event': 'seed', 'seed': options.seed}));
    await stderr.flush();
    final clock = Stopwatch()..start();
    final results = await _runActions(actions, options, clock);
    clock.stop();
    await checkpoint(_Pause.checks, {'phase': 'checks'});

    final successful = [
      for (final result in results)
        if (result.error == null) result.action,
    ];
    final failedActions = results.length - successful.length;
    final invariants = await measurements.checkInvariants(actions, successful);
    final delta = await measurements.deadlockDelta(before);
    final deadlocks = delta == 0
        ? const <Map<String, Object>>[]
        : await measurements.deadlocks(
            since,
            {for (final result in results) ...result.backends},
          );
    if (failedActions > 0 ||
        invariants.containsValue('fail') ||
        deadlocks.length != delta) {
      exitCode = 1;
      if (failedActions > 0) {
        stderr.writeln('Soak actions failed: $failedActions');
      }
      for (final entry in invariants.entries) {
        if (entry.value == 'fail') {
          stderr.writeln('Invariant failed: ${entry.key}');
        }
      }
      if (deadlocks.length != delta) {
        stderr.writeln(
          'PostgreSQL reported $delta deadlocks and logged ${deadlocks.length}',
        );
      }
    }
    stdout.writeln(
      jsonEncode({
        'database': database,
        'seed': options.seed,
        'configuredDurationMs': options.duration.inMilliseconds,
        'elapsedMs': clock.elapsedMilliseconds,
        'actionCount': results.length,
        'actions': results.map((result) => result.toJson()).toList(),
        'actionWeights': {
          for (final path in SoakPath.values) path.label: path.weight,
        },
        ..._summarize(actions, results),
        'postgresSettings': measurements.settings,
        'deadlockDelta': delta,
        'deadlocks': deadlocks,
        'invariants': invariants,
      }),
    );
    await stdout.flush();
    if (lines != null) {
      while (await lines.moveNext()) {
        // Keep the database available until the caller closes stdin.
      }
    }
  } finally {
    try {
      await getIt.reset();
    } finally {
      await db.close();
      await lines?.cancel();
    }
  }
}

Future<List<_Result>> _runActions(
  SoakActions actions,
  _Options options,
  Stopwatch clock,
) async {
  // Schedule from the seed and fixed offered load, independently of when
  // a previous action finishes. Leave a full tick before the hard cutoff.
  const tick = Duration(milliseconds: 100);
  final random = Random(options.seed);
  final inFlight = <Future<_Result>>[];
  for (var index = 0; tick * (index + 1) <= options.duration; index++) {
    final delay = tick * index - clock.elapsed;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final action = actions.choose(random, index);
    final started = clock.elapsed;
    if (started >= options.duration) break;
    inFlight.add(_call(action, clock, started.inMilliseconds));
  }
  // A positive duration shorter than a tick can still exercise one call.
  if (inFlight.isEmpty) {
    final action = actions.choose(random, 0);
    final started = clock.elapsed;
    if (started < options.duration) {
      inFlight.add(_call(action, clock, started.inMilliseconds));
    }
  }
  final remaining = options.duration - clock.elapsed;
  if (remaining > Duration.zero) {
    await Future<void>.delayed(
      Duration(milliseconds: remaining.inMilliseconds + 1),
    );
  }
  return Future.wait(inFlight);
}

typedef _Result = ({
  SoakAction action,
  int started,
  int latency,
  int retries,
  Set<String> backends,
  Object? error,
});

extension on _Result {
  Map<String, Object?> toJson() => {
    ...action.choice,
    'startedAtMs': started,
    'latencyMs': latency,
    'outcome': error == null ? 'success' : 'error',
    if (error case ServerException(:final code)) 'sqlstate': code,
    'retries': retries,
  };
}

Future<_Result> _call(SoakAction action, Stopwatch clock, int started) async {
  final observation = _Observation();
  stderr.writeln(jsonEncode({'event': 'action-start', ...action.choice}));
  Object? error;
  try {
    await PostgresObservation.run(observation, action.run);
  } on Exception catch (failure) {
    error = failure;
  }
  return (
    action: action,
    started: started,
    latency: clock.elapsedMilliseconds - started,
    retries: observation.retries,
    backends: observation.backends,
    error: error,
  );
}

final class _Observation implements PostgresObservation {
  final backends = <String>{};
  final _lastFailure = <Object>{};
  int retries = 0;

  @override
  void acquiredBackend(String? pid) {
    if (pid != null) backends.add(pid);
  }

  @override
  Future<void> transactionStarted() async {}

  @override
  void transactionEnded(Object? retryGroup, Object? error) {
    if (retryGroup == null) return;
    if (_lastFailure.remove(retryGroup)) retries++;
    if (error is ServerException &&
        isPostgresDeadlockOrSerializationFailure(error)) {
      _lastFailure.add(retryGroup);
    }
  }
}

Map<String, Object> _summarize(SoakActions actions, List<_Result> results) {
  final samples = {for (final path in SoakPath.values) path: <int>[]};
  final retries = {for (final path in SoakPath.values) path: 0};
  for (final result in results) {
    final path = result.action.path;
    samples[path]?.add(result.latency);
    retries.update(path, (count) => count + result.retries);
  }

  Map<String, Object?> distribution(List<int> times) {
    times.sort();
    int? percentile(double fraction) =>
        times.isEmpty ? null : times[(times.length * fraction).ceil() - 1];
    return {
      'count': times.length,
      'p50': percentile(.50),
      'p99': percentile(.99),
      'max': times.lastOrNull,
    };
  }

  Map<String, double> shares<T>(
    Iterable<T> population,
    Iterable<T> selected,
    T hot,
  ) => {
    'populationShare': 1 / population.length,
    'targetShare': selected.isEmpty
        ? 0
        : selected.where((target) => target == hot).length / selected.length,
  };

  return {
    'actionCounts': {
      for (final entry in samples.entries) entry.key.label: entry.value.length,
    },
    'latencyMs': {
      for (final entry in samples.entries)
        entry.key.label: distribution(entry.value),
    },
    'retriesByPath': {
      for (final entry in retries.entries) entry.key.label: entry.value,
    },
    'hotTargets': {
      'owners': shares(
        actions.owners,
        results.map((result) => result.action.owner),
        actions.hotOwner,
      ),
      'pairs': shares(
        actions.pairs,
        [
          for (final result in results) ?result.action.pair,
        ],
        actions.hotPair,
      ),
      'requests': shares(
        actions.requests.keys,
        [
          for (final result in results) ?result.action.request,
        ],
        actions.hotRequest,
      ),
    },
  };
}

/// Bulk background population (users with ~4 Requests each) so the soak runs
/// against tables of realistic size (perfsynth scale: 3.3k users, 14k beacons).
Future<void> _populateScale(String database, int users) async {
  final db = await CollisionFixtureStore.connect(database);
  try {
    await db.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'US' || lpad(i::text, 11, '0'), 'Scale ' || i,
       'S' || lpad(i::text, 43, 'a')
FROM generate_series(1, @n) AS i
'''),
      parameters: {'n': users},
    );
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, forward_policy, is_discoverable,
   published_at)
SELECT 'BS' || lpad(i::text, 11, '0'),
       'US' || lpad(((i - 1) % @n + 1)::text, 11, '0'),
       'Scale request ' || i, '', @kind, @policy, false, now()
FROM generate_series(1, @n * 4) AS i
'''),
      parameters: {
        'n': users,
        'kind': BeaconKind.request.value,
        'policy': BeaconForwardPolicyValue.open.value,
      },
    );
  } finally {
    await db.close();
  }
}
