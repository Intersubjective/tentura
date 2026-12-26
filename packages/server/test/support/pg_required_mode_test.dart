@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/env.dart';

import 'ci_shard_simulation.dart';
import 'disposable_pg_target.dart';

/// Nothing listens on TCP port 1, so the admin probe is refused immediately.
DisposablePgTarget _unreachableTarget() {
  Env envFor(String database) => Env(
    environment: Environment.test,
    pgHost: '127.0.0.1',
    pgPort: 1,
    pgDatabase: database,
    pgUsername: 'postgres',
    pgPassword: 'password',
    printEnv: false,
    isDebugModeOn: false,
  );
  return DisposablePgTarget(
    adminEnv: envFor('postgres'),
    databaseEnv: envFor('tentura_test_required_mode'),
    templateEnv: envFor(templateDatabaseName),
    databaseName: 'tentura_test_required_mode',
    envVarName: 'TENTURA_REQUIRED_MODE_TEST_DB',
  );
}

void main() {
  group('pgSkipReason', () {
    test(
      'returns a skip reason when Postgres is unreachable and REQUIRED mode '
      'is not set',
      () async {
        final reason = await pgSkipReason(
          _unreachableTarget(),
          environment: const <String, String>{},
        );

        expect(reason, isNotNull);
        expect(reason, isNotEmpty);
      },
    );

    test(
      'returns a skip reason when REQUIRED mode is set to a value other '
      'than 1',
      () async {
        final reason = await pgSkipReason(
          _unreachableTarget(),
          environment: const {'TENTURA_PG_TESTS_REQUIRED': '0'},
        );

        expect(reason, isNotNull);
      },
    );

    test(
      'throws instead of skipping when Postgres is unreachable and '
      'TENTURA_PG_TESTS_REQUIRED=1',
      () async {
        await expectLater(
          pgSkipReason(
            _unreachableTarget(),
            environment: const {'TENTURA_PG_TESTS_REQUIRED': '1'},
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Postgres required (TENTURA_PG_TESTS_REQUIRED=1) but not '
                  'reachable',
            ),
          ),
        );
      },
    );
  });

  group('IsolatedHasuraSession.isDockerAvailable (via child process)', () {
    late Directory emptyPathDir;

    setUpAll(() {
      emptyPathDir = Directory.systemTemp.createTempSync('tentura_no_docker_');
    });

    tearDownAll(() {
      emptyPathDir.deleteSync(recursive: true);
    });

    /// Runs the probe with a PATH that contains no `docker` binary.
    Future<String> probeWithoutDocker({
      required bool required,
      bool evidence = false,
      bool ci = false,
    }) async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        [
          'test/support/docker_availability_probe.dart',
          if (evidence) 'evidence',
        ],
        environment: {
          'PATH': emptyPathDir.path,
          'TENTURA_PG_TESTS_REQUIRED': required ? '1' : '0',
          'CI': '$ci',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      return (result.stdout as String).trim();
    }

    test(
      'returns false when docker is missing and REQUIRED mode is not set',
      () async {
        expect(await probeWithoutDocker(required: false), 'returned:false');
      },
    );

    test(
      'throws instead of returning false when docker is missing and '
      'TENTURA_PG_TESTS_REQUIRED=1',
      () async {
        expect(await probeWithoutDocker(required: true), startsWith('threw:'));
      },
    );

    test('an evidence suite skips its Hasura reads on CI only', () async {
      expect(
        await probeWithoutDocker(required: false, evidence: true, ci: true),
        startsWith('returned:NOT RUN: the app read: Docker not available'),
      );
      expect(
        await probeWithoutDocker(required: false, evidence: true),
        startsWith('threw:Bad state: NOT RUN: the app read'),
      );
    });
  });

  group(
    'a Pipeline shard without a reachable Docker',
    timeout: const Timeout(Duration(minutes: 3)),
    () {
      late Directory emptyPathDir;
      late List<Map<String, String>> pgShard;
      late List<Map<String, String>> otherShards;

      setUpAll(() async {
        emptyPathDir = Directory.systemTemp.createTempSync(
          'tentura_no_docker_',
        );
        pgShard = [
          for (final target in pgTargets)
            ...(await runShard(target)).environments,
        ];
        otherShards = [
          for (final target in nonPgTargets)
            ...(await runShard(target)).environments,
        ];
      });

      tearDownAll(() {
        emptyPathDir.deleteSync(recursive: true);
      });

      /// Runs the probe with exactly the variables a shard's test container
      /// gets from pipeline.yml, and no `docker` binary.
      Future<Set<String>> probe(
        List<Map<String, String>> environments, [
        String mode = 'available',
      ]) async {
        expect(environments, isNotEmpty);
        final distinct = {
          for (final env in environments)
            // Which shard it is does not matter for Docker.
            {...env}
              ..remove('SHARD')
              ..remove('SHARD_NAME'),
        };
        final unique = {for (final env in distinct) '$env': env}.values;
        final results = await Future.wait([
          for (final env in unique)
            Process.run(
              Platform.resolvedExecutable,
              ['test/support/docker_availability_probe.dart', mode],
              includeParentEnvironment: false,
              environment: {
                for (final name in ['HOME', 'PUB_CACHE', 'TMPDIR'])
                  name: ?Platform.environment[name],
                ...env,
                'PATH': emptyPathDir.path,
              },
            ),
        ]);
        return {
          for (final result in results) (result.stdout as String).trim(),
        };
      }

      final threwForDocker = everyElement(
        allOf(startsWith('threw:'), contains('Docker')),
      );

      test(
        'fails an evidence suite on a pg shard, and only reports it as not run '
        'on a CI job without Docker by design',
        () async {
          expect(await probe(pgShard, 'evidence'), threwForDocker);
          expect(
            await probe(otherShards, 'evidence'),
            everyElement(
              allOf(
                startsWith('returned:NOT RUN:'),
                contains('Docker not available'),
              ),
            ),
          );
        },
      );

      test('fails the Docker availability check on a pg shard only', () async {
        expect(await probe(pgShard), threwForDocker);
        expect(await probe(otherShards), {'returned:false'});
      });

      test('fails a suite that asks for a skip reason on a pg shard, and skips '
          'it visibly elsewhere', () async {
        expect(await probe(pgShard, 'skip'), threwForDocker);
        expect(
          await probe(otherShards, 'skip'),
          everyElement(
            allOf(startsWith('returned:'), contains('Docker not available')),
          ),
        );
      });
    },
  );
}
