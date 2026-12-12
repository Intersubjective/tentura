@Tags(['repo-files'])
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const _guard = 'test/architecture/pg_pool_size_one_ci_mode_test.dart';
const _guardTestName =
    'pool-size-1 CI mode every pg tag declaration in a test file that sizes '
    'its own pool above one connection also carries the multi-connection tag';
const _fixtureGuardTestName =
    'pool-size-1 CI mode every pg test consuming a fixture that sizes the '
    'pool above one connection carries the multi-connection tag';

Future<ProcessResult> _runPoolTagGuard(
  Directory workingDirectory, {
  String testName = _guardTestName,
}) async {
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
      '--name=^${RegExp.escape(testName)}\$',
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

  test(
    'the fixture-consumer pool tag guard passes on the server checkout '
    'in consecutive runs',
    () async {
      final checkout = Directory.current;
      final runs = [
        await _runPoolTagGuard(checkout, testName: _fixtureGuardTestName),
        await _runPoolTagGuard(checkout, testName: _fixtureGuardTestName),
      ];
      expect(
        runs.map((result) => result.exitCode),
        orderedEquals([0, 0]),
        reason: runs
            .map((result) => '${result.stdout}${result.stderr}')
            .join('\n'),
      );
      for (final result in runs) {
        expect(result.stdout, contains(_fixtureGuardTestName));
        expect(result.stdout, contains('+1: All tests passed!'));
      }
    },
    timeout: const Timeout(Duration(seconds: 195)),
  );

  test(
    'fixture consumers need the extra tag only for pools above one connection',
    () async {
      final fixture = Directory.systemTemp.createTempSync('pg_fixture_tags_');
      addTearDown(() => fixture.deleteSync(recursive: true));

      final fixtureGuard = File('${fixture.path}/$_guard')
        ..createSync(recursive: true);
      File(_guard).copySync(fixtureGuard.path);
      File('dart_test.yaml').copySync('${fixture.path}/dart_test.yaml');

      const consumerDirectory = 'test/agent/budget';
      final budget = Directory('${fixture.path}/$consumerDirectory')
        ..createSync(recursive: true);
      for (final (name, fixtureClass, capacity, tags) in [
        ('agent_budget', 'AgentBudgetPgFixture', 1, "'pg'"),
        (
          'concurrent_budget',
          'ConcurrentBudgetPgFixture',
          2,
          "'pg', 'multi-connection'",
        ),
      ]) {
        File('${budget.path}/${name}_pg_fixture.dart').writeAsStringSync('''
int startPool({required int maxConnectionCount}) => maxConnectionCount;

final class $fixtureClass {
  $fixtureClass(this.capacity);

  final int capacity;

  static Future<void> register(
    String name,
    void Function($fixtureClass Function()) tests,
  ) async {
    const connections = $capacity;
    final capacity = startPool(maxConnectionCount: connections);
    tests(() => $fixtureClass(capacity));
  }
}
''');
        File('${budget.path}/${name}_units_pg_test.dart').writeAsStringSync('''
@Tags([$tags])
library;

import 'package:test/test.dart';

import '${name}_pg_fixture.dart';

Future<void> main() => $fixtureClass.register('units', (fixture) {
  test('uses the requested pool size', () {
    expect(fixture().capacity, $capacity);
  });
});
''');
      }

      Future<ProcessResult> runGuard() =>
          _runPoolTagGuard(fixture, testName: _fixtureGuardTestName);

      final compliant = await runGuard();
      final concurrentConsumer = File(
        '${budget.path}/concurrent_budget_units_pg_test.dart',
      );
      concurrentConsumer.writeAsStringSync(
        concurrentConsumer.readAsStringSync().replaceFirst(
          ", 'multi-connection'",
          '',
        ),
      );
      final missingTag = await runGuard();
      final singleConnectionFixture = File(
        '${budget.path}/agent_budget_pg_fixture.dart',
      );
      singleConnectionFixture.writeAsStringSync(
        singleConnectionFixture.readAsStringSync().replaceFirst(
          'connections = 1',
          'connections = 2',
        ),
      );
      final budgetConsumer = File(
        '${budget.path}/agent_budget_units_pg_test.dart',
      );
      budgetConsumer.writeAsStringSync(
        budgetConsumer.readAsStringSync().replaceFirst(
          'capacity, 1',
          'capacity, 2',
        ),
      );
      final enlargedPool = await runGuard();

      final runs = [compliant, missingTag, enlargedPool];
      final outputs = runs
          .map((result) => '${result.stdout}\n${result.stderr}')
          .toList();
      expect(
        runs.map((result) => result.exitCode),
        orderedEquals([0, 1, 1]),
        reason: outputs.join('\n'),
      );
      expect(outputs.first, contains(_fixtureGuardTestName));
      expect(outputs.first, contains('+1: All tests passed!'));

      final offenderPattern = RegExp(
        r'test/(?:[\w-]+/)*[\w-]+_test\.dart: @Tags',
      );
      const concurrentOffender =
          '$consumerDirectory/concurrent_budget_units_pg_test.dart: @Tags';
      const budgetOffender =
          '$consumerDirectory/agent_budget_units_pg_test.dart: @Tags';
      for (final (output, expectedOffenders) in [
        (outputs[1], [concurrentOffender]),
        (outputs[2], [concurrentOffender, budgetOffender]),
      ]) {
        expect(output, contains('$_fixtureGuardTestName [E]'), reason: output);
        expect(
          offenderPattern.allMatches(output).map((match) => match[0]),
          unorderedEquals(expectedOffenders),
          reason: output,
        );
      }
    },
    timeout: const Timeout(Duration(seconds: 285)),
  );
}
