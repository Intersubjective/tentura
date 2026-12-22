@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'dart:async';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';

const _probe =
    'test/data/database/m0148_lifecycle_lock_contention_pg_test.dart';
const _migration =
    'test/data/database/m0148_user_availability_migration_test.dart';

/// The outer probe must compile and run before the wrapper hits [main]; that
/// is honest one-shot startup, not lock polling ([kStableStateWait]).
const _nestedMigrationStartBarrierWait = Duration(minutes: 2);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_TEST_LIFECYCLE_REQUESTER_DB',
    defaultNamePrefix: 'tentura_test_lifecycle_requester',
  );
  final skip = await pgSkipReason(target);
  test(
    'the contention probe waits for its migration requester, not peer suites',
    () async {
      final server = Directory.current;
      final repo = server.parent.parent;
      final scratch = await Directory.systemTemp.createTemp(
        'lifecycle-requester-',
      );
      addTearDown(() => scratch.delete(recursive: true));

      // Use a private admin database: even the other pg suites in this run
      // must not be able to change the queue we are observing.
      final control = await Connection.open(
        target.adminEnv.pgEndpoint,
        settings: target.adminEnv.pgEndpointSettings,
      );
      addTearDown(control.close);
      await control.execute('CREATE DATABASE "${target.databaseName}"');
      addTearDown(
        () => control.execute(
          'DROP DATABASE "${target.databaseName}" WITH (FORCE)',
        ),
      );
      final cwd = await _stageMigration(repo, server, scratch);
      ProcessResult? result;
      final run = Process.run(
        'timeout',
        [
          '--kill-after=2s',
          '180s',
          Platform.resolvedExecutable,
          'test',
          '${server.path}/$_probe',
          '--reporter=expanded',
        ],
        workingDirectory: cwd.path,
        environment: {'POSTGRES_ADMIN_DBNAME': target.databaseName},
      ).then((value) => result = value);
      addTearDown(() async {
        await run;
      });

      final ready = File('${cwd.path}/migration-ready');
      final proceed = File('${cwd.path}/migration-proceed');
      try {
        await _until(
          () async => ready.existsSync() || result != null,
          'the migration suite to reach the start barrier',
          budget: _nestedMigrationStartBarrierWait,
        );
        expect(
          result,
          isNull,
          reason:
              'Probe exited before the migration started: '
              '${result?.stdout}\n${result?.stderr}',
        );
        await _verifyNoPrematureRelease(target.databaseEnv);
      } finally {
        await proceed.writeAsString('proceed');
      }

      final completed = await run;
      expect(
        completed.exitCode,
        0,
        reason: '${completed.stdout}\n${completed.stderr}',
      );
      expect(completed.stdout, contains('All tests passed!'));
      expect(
        completed.stdout,
        isNot(contains('~1')),
        reason: 'The original contention probe must actually run.',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

/// Run the same migration suite the probe normally launches, but pause it
/// before setUpAll queues. Only the scratch workspace sees the wrapper.
Future<Directory> _stageMigration(
  Directory repo,
  Directory server,
  Directory scratch,
) async {
  for (final name in [
    'pubspec.yaml',
    'pubspec.lock',
    'pubspec_overrides.yaml',
  ]) {
    await File('${repo.path}/$name').copy('${scratch.path}/$name');
  }
  for (final name in ['hasura', 'lib']) {
    await Link('${scratch.path}/$name').create('${repo.path}/$name');
  }
  final tool = await Directory('${scratch.path}/.dart_tool').create();
  for (final name in ['package_config.json', 'package_graph.json']) {
    await File('${repo.path}/.dart_tool/$name').copy('${tool.path}/$name');
  }
  // Both nested suites start before the barrier. Give them a private copy
  // of the compiled test runner so startup doesn't include rebuilding it
  // from source or let pub write into the original workspace.
  final runner = Directory('${repo.path}/.dart_tool/pub/bin/test');
  if (runner.existsSync()) {
    final copy = await Directory(
      '${tool.path}/pub/bin/test',
    ).create(recursive: true);
    await for (final file in runner.list()) {
      if (file is File && file.path.endsWith('.snapshot')) {
        await file.copy('${copy.path}/${file.uri.pathSegments.last}');
      }
    }
  }
  final packages = await Directory('${scratch.path}/packages').create();
  await for (final package in Directory('${repo.path}/packages').list()) {
    final name = package.path.split('/').last;
    if (name != 'server') {
      await Link('${packages.path}/$name').create(package.path);
    }
  }
  final cwd = await Directory('${packages.path}/server').create();
  for (final name in ['pubspec.yaml', 'dart_test.yaml', 'lib']) {
    await Link('${cwd.path}/$name').create('${server.path}/$name');
  }
  final wrapper = File('${cwd.path}/$_migration');
  await wrapper.create(recursive: true);
  final migrationUri = server.uri.resolve(_migration);
  await wrapper.writeAsString('''
@Tags(['pg'])
library;
import 'dart:io';
import 'package:test/test.dart';
import '$migrationUri' deferred as migration;

Future<void> main() async {
  await File('migration-ready').writeAsString('ready');
  while (!await File('migration-proceed').exists()) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  await migration.loadLibrary();
  await migration.main();
}
''');
  return cwd;
}

Future<void> _verifyNoPrematureRelease(Env adminEnv) async {
  final monitor = await Connection.open(
    adminEnv.pgEndpoint,
    settings: adminEnv.pgEndpointSettings,
  );
  final releasePeers = Completer<void>();
  final peerAcquired = Completer<void>();
  final pids = <int>[];
  final contenders = List.generate(
    2,
    (_) => withDisposablePgLifecycleLock(
      adminEnv,
      () async {
        if (!peerAcquired.isCompleted) peerAcquired.complete();
        await releasePeers.future;
      },
      onBackendReady: pids.add,
    ),
  );
  // Attach handlers before polling so concurrent connection failures are not
  // reported as unhandled errors.
  final drained = Future.wait(contenders);
  unawaited(drained.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  try {
    final seenPolls = <String>{};
    var bothQueued = false;
    await _until(() async {
      if (peerAcquired.isCompleted) return true;
      if (pids.length < 2) return false;
      if (!bothQueued) {
        final waiters = await monitor.execute('''
SELECT pid FROM pg_locks
WHERE database = (SELECT oid FROM pg_database WHERE datname = current_database())
  AND locktype = 'advisory' AND NOT granted AND pid IN (${pids.join(',')})
''');
        bothQueued = waiters.length == 2;
        if (!bothQueued) return false;
      }
      // Let the probe recheck the queue while the real requester remains
      // gated. Query timestamps are a progress barrier, not the assertion:
      // only an actual grant to a peer proves the release was premature.
      final polls = await monitor.execute('''
SELECT pid::text || ':' || query_start::text FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid()
  AND (query LIKE '%pg_locks%' OR query LIKE '%pg_stat_activity%'
       OR query LIKE '%pg_blocking_pids%')
''');
      seenPolls.addAll(polls.map((row) => row.single! as String));
      return seenPolls.length >= 3 || peerAcquired.isCompleted;
    }, 'the probe to observe the competing lifecycle requests');
    expect(
      peerAcquired.isCompleted,
      isFalse,
      reason:
          'The probe released its blocker while the intended migration '
          'requester was still gated. Only peer suites had requested the lock.',
    );
  } finally {
    releasePeers.complete();
    // The peers need the migration gate opened before they can drain on a
    // passing run, so the caller awaits them in its teardown instead.
    addTearDown(() async {
      await drained.timeout(kCompletionWait);
    });
    await monitor.close();
  }
}

Future<void> _until(
  Future<bool> Function() condition,
  String description, {
  Duration budget = kStableStateWait,
}) async {
  final clock = Stopwatch()..start();
  while (!await condition()) {
    if (clock.elapsed >= budget) {
      fail('Timed out waiting for $description');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
