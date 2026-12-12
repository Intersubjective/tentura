@Tags(['pg', 'mr'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'constellation_discoverable_keyset_scan_pg_test.dart'
    show
        constellationSparseFixturePauseEnvVar,
        constellationSparseFixturePausedMessage;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_FIXTURE_ISOLATION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_constellation_isolation',
  );
  final skipReason = await pgSkipReason(target);
  if (skipReason != null) {
    test('Postgres unavailable', () {}, skip: skipReason);
    return;
  }

  test(
    'the next constellation scan has an isolated fixture after a timeout',
    () async {
      const sparse =
          'a sparse readable population is found with every candidate asked '
          'about at most once';
      const next = 'rejected candidates behind the cap are never examined';

      // The timeout is the stimulus. Use both cases in the same child so
      // their real fixture writers and cleanup can interact. The combined
      // landing gate exercises the normal deadline under its own load.
      final child = await Process.run(
        'timeout',
        [
          '--kill-after=2s',
          '25s',
          Platform.resolvedExecutable,
          'test',
          '--reporter=json',
          '--name=$sparse|$next',
          'test/data/repository/constellation_discoverable_keyset_scan_pg_test.dart',
        ],
        environment: {
          ...Platform.environment,
          constellationSparseFixturePauseEnvVar: '1',
          'TENTURA_CONSTELLATION_DISCOVERABLE_KEYSET_PG_TEST_DB':
              target.databaseName,
          'TENTURA_PG_TESTS_REQUIRED': '1',
        },
      );
      final output = '${child.stdout}\n${child.stderr}';
      final events = [
        for (final line in const LineSplitter().convert(child.stdout as String))
          if (line.startsWith('{')) jsonDecode(line) as Map<String, dynamic>,
      ];

      Object? testId(String name) {
        final starts = [
          for (final event in events)
            if (event['type'] == 'testStart' &&
                ((event['test']! as Map<String, dynamic>)['name'] as String)
                    .endsWith(name))
              (event['test']! as Map<String, dynamic>)['id'],
        ];
        expect(starts, hasLength(1), reason: output);
        return starts.single;
      }

      final sparseId = testId(sparse);
      final nextId = testId(next);
      final outcomes = [
        for (final event in events)
          if (event['type'] == 'testDone' && event['hidden'] == false)
            (
              id: event['testID'],
              result: event['result'],
              skip: event['skipped'],
            ),
      ];
      final errors = [
        for (final event in events)
          if (event['type'] == 'error')
            (id: event['testID'], message: event['error'] as String),
      ];
      expect(
        events.where(
          (event) =>
              event['type'] == 'print' &&
              event['testID'] == sparseId &&
              event['message'] == constellationSparseFixturePausedMessage,
        ),
        hasLength(1),
        reason: output,
      );

      expect(
        child.exitCode,
        1,
        reason: 'Expected the induced timeout.\n$output',
      );
      expect(outcomes, [
        (id: sparseId, result: 'error', skip: false),
        (id: nextId, result: 'success', skip: false),
      ], reason: output);
      expect(
        errors,
        [
          (
            id: sparseId,
            message:
                'TimeoutException after 0:00:05.000000: '
                'Test timed out after 5 seconds.',
          ),
        ],
        reason: 'The timed-out fixture must produce no late failures.\n$output',
      );
    },
    timeout: const Timeout(Duration(seconds: 29)),
  );
}
