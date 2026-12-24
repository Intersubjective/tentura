@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart' show pgTestsRequiredEnvVar;

/// The Request state suite needs Docker only for its isolated Hasura engine.
/// Its PostgreSQL-only checks (expansion, limits, cursors bound to one
/// Request and principal) must still run on the CI pg shards, which have
/// PostgreSQL but no Docker.
const _suite = 'test/agent/mcp/mcp_request_state_pg_test.dart';

const _postgresOnly = [
  'Request state advertises selective, bounded read sections',
  'returns only selected sections and keeps empty pages explicit',
  'refuses unknown expansions without returning partial state',
  'enforces each section limit before returning data',
  'pages three links in UI order independently of media and other sections',
  'rejects link cursors for another Request, principal or section',
];

void main() {
  test(
    'without Docker the PostgreSQL-only Request state checks still run and pass',
    () async {
      final environment = Map<String, String>.of(Platform.environment)
        ..remove(pgTestsRequiredEnvVar)
        // `docker info` fails against a socket that does not exist.
        ..['DOCKER_HOST'] = 'unix:///nonexistent/tentura-no-docker.sock';
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['test', '--reporter', 'json', '--concurrency', '1', _suite],
        environment: environment,
        includeParentEnvironment: false,
      );
      final stderrText = process.stderr.transform(utf8.decoder).join();
      final names = <int, String>{};
      final outcomes = <String, String>{};
      await for (final line
          in process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (!line.startsWith('{')) continue;
        final event = jsonDecode(line) as Map<String, Object?>;
        switch (event['type']) {
          case 'testStart':
            final test = event['test']! as Map<String, Object?>;
            names[test['id']! as int] = test['name']! as String;
          case 'testDone':
            final name = names[event['testID']! as int];
            if (name == null) break;
            outcomes[name] = event['skipped'] == true
                ? 'skipped'
                : event['result']! as String;
        }
      }
      final exitCode = await process.exitCode.timeout(
        const Duration(minutes: 1),
      );
      final log = 'exit $exitCode\n$outcomes\n${await stderrText}';
      for (final expected in _postgresOnly) {
        final matches = outcomes.entries
            .where((entry) => entry.key.endsWith(expected))
            .toList();
        expect(matches, hasLength(1), reason: 'No run of "$expected":\n$log');
        expect(
          matches.single.value,
          'success',
          reason: '"$expected" must run without Docker:\n$log',
        );
      }
      // Without Docker only the Hasura-backed checks may skip; nothing in
      // the suite fails.
      expect(
        outcomes.values.where(
          (outcome) => outcome != 'success' && outcome != 'skipped',
        ),
        isEmpty,
        reason: log,
      );
      expect(exitCode, 0, reason: log);
    },
    timeout: const Timeout(Duration(minutes: 9)),
  );
}
