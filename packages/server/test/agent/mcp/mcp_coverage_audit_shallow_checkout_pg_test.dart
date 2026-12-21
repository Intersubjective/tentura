@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// A shallow CI checkout lacks only the audit's baseline commit. The
/// documented audit command and its exact row totals need no history, so
/// they must still be checked there instead of being skipped with it.
const _suite = 'test/agent/mcp/mcp_coverage_inventory_pg_test.dart';
const _audit =
    'documented checkout audit succeeds with exact row totals and no '
    'unlisted operations, routes or tools';

void main() {
  test(
    'a shallow CI checkout still runs the documented audit and its row totals',
    () async {
      // A `git` that reports a shallow clone, as actions/checkout depth 1
      // does, and otherwise behaves as the real one.
      final shim = await Directory.systemTemp.createTemp('shallow-git-');
      addTearDown(() => shim.delete(recursive: true));
      final realGit = (await Process.run('bash', [
        '-c',
        'command -v git',
      ])).stdout.toString().trim();
      expect(realGit, isNotEmpty);
      final git = File('${shim.path}/git');
      await git.writeAsString('''
#!/usr/bin/env bash
if [ "\$1" = rev-parse ] && [ "\$2" = --is-shallow-repository ]; then
  echo true
  exit 0
fi
exec "$realGit" "\$@"
''');
      await Process.run('chmod', ['+x', git.path]);
      final environment = Map<String, String>.of(Platform.environment)
        ..['CI'] = 'true'
        ..['PATH'] = '${shim.path}:${Platform.environment['PATH']}';
      final shallow = await Process.run('git', [
        'rev-parse',
        '--is-shallow-repository',
      ], environment: environment);
      expect('${shallow.stdout}'.trim(), 'true', reason: 'Setup: shallow git');

      final process = await Process.start(
        Platform.resolvedExecutable,
        ['test', '--reporter', 'json', '--plain-name', _audit, _suite],
        environment: environment,
        includeParentEnvironment: false,
      );
      final stderrText = process.stderr.transform(utf8.decoder).join();
      final names = <int, String>{};
      final outcomes = <String, String>{};
      final errors = <String>[];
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
          case 'error':
            errors.add('${event['error']}');
          case 'testDone':
            final name = names[event['testID']! as int];
            if (name == null || !name.endsWith(_audit)) break;
            outcomes[name] = event['skipped'] == true
                ? 'skipped'
                : event['result']! as String;
        }
      }
      final exitCode = await process.exitCode.timeout(
        const Duration(minutes: 1),
      );
      final log =
          'exit $exitCode\n$outcomes\n${errors.join('\n')}\n'
          '${await stderrText}';
      expect(outcomes, hasLength(1), reason: 'No run of the audit:\n$log');
      expect(
        outcomes.values.single,
        'success',
        reason: 'The documented audit must run in a shallow checkout:\n$log',
      );
    },
    timeout: const Timeout(Duration(minutes: 9)),
  );
}
