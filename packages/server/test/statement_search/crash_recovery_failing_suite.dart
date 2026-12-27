/// A suite whose first test fails in the clean-exit check of a real server.
/// Not named `*_test.dart`: only `crash_recovery_failure_exit_pg_test.dart`
/// runs it, and reads what it prints.
@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'crash_recovery_fixture.dart';

Future<void> main() async {
  final target = CrashRecoveryFixture.newTarget('crash_failing_suite');
  final skipReason = await pgSkipReason(target);

  group('Failing suite', skip: skipReason, () {
    late CrashRecoveryFixture f;

    setUpAll(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final build = await Directory.systemTemp.createTemp('crash_failing_');
      addTearDown(() => build.delete(recursive: true));
      final server = await compileKernel(
        'test/statement_search/encoder_server_probe.dart',
        build,
      );
      final library = buildCrashingEncoder(build);
      print('SUITE_DATABASE:${target.databaseName}');
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      f = await CrashRecoveryFixture.prepare(
        session,
        server: [Platform.resolvedExecutable, server],
        command: const [],
        library: library,
      );
      addTearDown(f.people.db.close);
    });

    setUp(() => f.reset());

    test('fails when a worker writes no stop line', () async {
      // Still serving when the check of the other one fails, and never
      // stopped here on purpose: the teardown that `launch` registered has to
      // kill it, which the outer test verifies by its process ID.
      final bystander = await f.start();
      print('SUITE_SERVER_PID:${bystander.process.pid}');

      // With one web worker the server exits cleanly, but `Worker #1` never
      // writes a stop line.
      final other = await Directory.systemTemp.createTemp('crash_single_');
      addTearDown(() => other.delete(recursive: true));
      final server = await f.launch(
        directory: other,
        settings: const {'WORKERS_COUNT': '1'},
      );
      print('SUITE_SERVER_PID:${server.process.pid}');
      await eventually(
        () =>
            server.output.contains('Task worker started at ') &&
                server.output.contains('Worker #0 server started at ') &&
                _handlesSigterm(server.process.pid)
            ? true
            : null,
        () => 'The server never started.\n${server.output}',
      );
      await f.stop(server);
    });

    test('still runs the next test', () async {
      final server = await f.start();
      print('SUITE_SERVER_PID:${server.process.pid}');
      await f.stop(server);
    });
  });
}

bool _handlesSigterm(int pid) {
  final caught = RegExp(
    r'^SigCgt:\s+(\w+)$',
    multiLine: true,
  ).firstMatch(File('/proc/$pid/status').readAsStringSync())!.group(1)!;
  final sigterm = 1 << (ProcessSignal.sigterm.signalNumber - 1);
  return int.parse(caught, radix: 16) & sigterm != 0;
}
