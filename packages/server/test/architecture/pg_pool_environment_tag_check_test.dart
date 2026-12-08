@Tags(['repo-files'])
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const _guard = 'test/architecture/pg_pool_size_one_ci_mode_test.dart';
const _guardTestName =
    'pool-size-1 CI mode every pg tag declaration in a test file that sizes '
    'its own pool above one connection also carries the multi-connection tag';

Future<ProcessResult> _runPoolTagGuard(Directory workingDirectory) async {
  final packages = (await Isolate.packageConfig)!;
  final testLibrary = (await Isolate.resolvePackageUri(
    Uri.parse('package:test/test.dart'),
  ))!;
  return Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '90s',
      Platform.resolvedExecutable,
      '--packages=${packages.toFilePath()}',
      testLibrary.resolve('../bin/test.dart').toFilePath(),
      _guard,
      '--reporter=expanded',
      // The workflow-reading tests have their own repository dependencies.
      // Select only the source scan so it also runs in the isolated fixture.
      '--name=^${RegExp.escape(_guardTestName)}\$',
    ],
    workingDirectory: workingDirectory.path,
  );
}

void main() {
  test(
    'the pool tag guard passes on the server checkout in consecutive runs',
    () async {
      final checkout = Directory.current;
      final first = await _runPoolTagGuard(checkout);
      final second = await _runPoolTagGuard(checkout);
      expect(
        [first.exitCode, second.exitCode],
        [0, 0],
        reason:
            'First run:\n${first.stdout}${first.stderr}\n'
            'Second run:\n${second.stdout}${second.stderr}',
      );
      for (final result in [first, second]) {
        expect(result.stdout, contains(_guardTestName));
        expect(result.stdout, contains('All tests passed!'));
      }
    },
    timeout: const Timeout(Duration(seconds: 195)),
  );

  test(
    'the pool tag guard requires an extra tag only above one connection',
    () async {
      final fixture = Directory.systemTemp.createTempSync('pg_pool_tags_');
      addTearDown(() => fixture.deleteSync(recursive: true));

      final fixtureGuard = File('${fixture.path}/$_guard')
        ..createSync(recursive: true);
      File(_guard).copySync(fixtureGuard.path);
      File('dart_test.yaml').copySync('${fixture.path}/dart_test.yaml');

      for (final (name, capacity, tags) in [
        ('single_connection_pg_test.dart', '1', "'pg'"),
        ('two_connections_untagged_pg_test.dart', '2', "'pg'"),
        (
          'two_connections_tagged_pg_test.dart',
          '2',
          "'pg', 'multi-connection'",
        ),
      ]) {
        File('${fixture.path}/test/$name').writeAsStringSync('''
@Tags([$tags])
library;

import 'package:test/test.dart';

const serverEnvironment = {'POSTGRES_MAXCONN': '$capacity'};
''');
      }

      final result = await _runPoolTagGuard(fixture);

      final output = '${result.stdout}\n${result.stderr}';
      expect(result.exitCode, 1, reason: output);
      expect(output, contains('$_guardTestName [E]'), reason: output);
      expect(output, contains('Expected: empty'), reason: output);
      expect(
        output,
        contains('test/two_connections_untagged_pg_test.dart: @Tags'),
      );
      expect(
        output,
        isNot(contains('test/two_connections_tagged_pg_test.dart: @Tags')),
      );
      expect(
        output,
        isNot(contains('test/single_connection_pg_test.dart: @Tags')),
      );
    },
    timeout: const Timeout(Duration(seconds: 100)),
  );
}
