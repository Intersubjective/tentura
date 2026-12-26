// A CI pg shard treats a missing Docker as fatal. The check that simulates a
// job without Docker must still pass when it is started there.

@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../support/ci_shard_simulation.dart';

const _suite = 'test/agent/mcp/mcp_request_state_without_docker_pg_test.dart';
const _check =
    'without Docker the PostgreSQL-only Request state checks still run and pass';

void main() {
  test(
    'a missing Docker being fatal, as on a CI pg shard, leaves the Docker-less '
    'Request state check running and passing',
    () async {
      final environments = (await runShard(pgTargets.first)).environments;
      expect(environments, isNotEmpty);
      final emptyPath = Directory.systemTemp.createTempSync(
        'tentura_no_docker_',
      );
      addTearDown(() => emptyPath.deleteSync(recursive: true));

      // Only where to find Dart and the database comes from this host: a
      // fatal-Docker setting of the developer's own must not stand in for the
      // one pipeline.yml passes.
      final host = {
        for (final entry in Platform.environment.entries)
          if (const ['HOME', 'PUB_CACHE', 'TMPDIR'].contains(entry.key) ||
              entry.key.startsWith('POSTGRES_'))
            entry.key: entry.value,
      };

      for (final shard in environments) {
        final probe = await Process.run(
          Platform.resolvedExecutable,
          ['test/support/docker_availability_probe.dart'],
          includeParentEnvironment: false,
          environment: {...host, ...shard, 'PATH': emptyPath.path},
        );
        expect(
          (probe.stdout as String).trim(),
          startsWith('threw:'),
          reason:
              'the pg shard environment does not make a missing Docker fatal: '
              '${probe.stderr}',
        );

        final process = await Process.start(
          Platform.resolvedExecutable,
          ['test', '--reporter', 'json', _suite],
          includeParentEnvironment: false,
          environment: {
            ...host,
            'PATH': ?Platform.environment['PATH'],
            ...shard,
            // As the pooled run of the shard does.
            'TENTURA_TEST_PG_POOL_SIZE': '1',
          },
        );
        addTearDown(process.kill);
        final stdoutText = process.stdout.transform(utf8.decoder).join();
        final stderrText = process.stderr.transform(utf8.decoder).join();
        final exitCode = await process.exitCode.timeout(
          const Duration(minutes: 10),
        );
        final log = '${await stdoutText}\n${await stderrText}';
        expect(exitCode, 0, reason: log);

        // A skipped run exits 0 too. The check itself requires each
        // PostgreSQL-only Request state test to succeed unskipped.
        final events = [
          for (final line in const LineSplitter().convert(await stdoutText))
            if (line.startsWith('{')) jsonDecode(line) as Map<String, Object?>,
        ];
        final ids = [
          for (final event in events)
            if (event['type'] == 'testStart')
              if (event['test'] case {'id': final int id, 'name': _check}) id,
        ];
        expect(ids, hasLength(1), reason: log);
        final done = events.singleWhere(
          (e) => e['type'] == 'testDone' && e['testID'] == ids.single,
        );
        expect(done['result'], 'success', reason: log);
        expect(done['skipped'], isFalse, reason: log);
      }
    },
    timeout: const Timeout(Duration(minutes: 11)),
  );
}
