@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 15))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';

// A CI shard once did not finish after a failed clean-exit check. That was not
// reproduced: with a real server that writes no stop line for one worker,
// `dart test` ran the next test and exited with code 1, and no server it had
// started was left. This suite guards that behaviour.

/// A hang guard, not a latency contract: the inner suite compiles the server
/// and may queue for the suites that share MeritRank.
const _hangGuard = Duration(minutes: 10);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FAILURE_EXIT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_failure_exit',
  );
  final skipReason = await pgSkipReason(target);

  group(
    'A suite in which the clean-exit check of a real server fails',
    skip: skipReason ?? (Platform.isLinux ? null : 'Requires /proc.'),
    () {
      late int exitCode;
      late String log;
      final names = <int, String>{};
      final results = <String, String>{};
      final errors = <String, String>{};
      final printed = <String>[];

      setUpAll(() async {
        // A process group of its own, so that a hang leaves nothing behind.
        final run = await Process.start('setsid', [
          Platform.resolvedExecutable,
          'test',
          '--reporter=json',
          'test/statement_search/crash_recovery_failing_suite.dart',
        ]);
        addTearDown(() => Process.run('kill', ['-KILL', '--', '-${run.pid}']));
        final output = StringBuffer();
        final drained = Future.wait([
          run.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .forEach((line) {
                output.writeln(line);
                if (!line.startsWith('{')) return;
                final event = jsonDecode(line) as Map<String, Object?>;
                switch (event['type']) {
                  case 'testStart':
                    final started = event['test']! as Map<String, Object?>;
                    names[started['id']! as int] = started['name']! as String;
                  case 'testDone':
                    results[names[event['testID']]!] = event['skipped']! as bool
                        ? 'skipped'
                        : event['result']! as String;
                  case 'error':
                    final name = names[event['testID']]!;
                    errors[name] = '${errors[name] ?? ''}${event['error']}\n';
                  case 'print':
                    printed.add(event['message']! as String);
                }
              }),
          run.stderr.transform(utf8.decoder).forEach(output.write),
        ]);
        exitCode = await run.exitCode.timeout(
          _hangGuard,
          onTimeout: () => fail('The test process never ended.\n$output'),
        );
        await drained.timeout(
          const Duration(seconds: 30),
          onTimeout: () => fail('Something kept the output open.\n$output'),
        );
        log = '$output';
      });

      List<String> reported(String key) => [
        for (final line in printed)
          if (line.startsWith('$key:')) line.substring(key.length + 1),
      ];

      test('reports the failure, runs the next test and ends by itself', () {
        const failed = 'Failing suite fails when a worker writes no stop line';
        expect(results[failed], 'failure', reason: log);
        expect(errors[failed], contains('Worker #1'), reason: log);
        expect(errors[failed], contains('Worker #0 stoped at '), reason: log);
        expect(
          results['Failing suite still runs the next test'],
          'success',
          reason: log,
        );
        expect(exitCode, 1, reason: log);
      });

      test('leaves no server process and no database behind', () async {
        final pids = reported('SUITE_SERVER_PID');
        expect(pids, hasLength(3), reason: log);
        expect(
          [
            for (final pid in pids)
              if (Directory('/proc/$pid').existsSync()) pid,
          ],
          isEmpty,
          reason: log,
        );
        final database = reported('SUITE_DATABASE').single;
        final admin = await Connection.open(
          target.adminEnv.pgEndpoint,
          settings: target.adminEnv.pgEndpointSettings,
        );
        addTearDown(admin.close);
        expect(
          await admin.execute(
            Sql.named('SELECT 1 FROM pg_database WHERE datname = @name'),
            parameters: {'name': database},
          ),
          isEmpty,
          reason: log,
        );
      });
    },
  );
}
