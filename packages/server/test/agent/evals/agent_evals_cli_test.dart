import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory bin;
  late File marker;

  setUp(() async {
    bin = await Directory.systemTemp.createTemp('eval-fake-claude-');
    addTearDown(() => bin.delete(recursive: true));
    marker = File('${bin.path}/started');
    final claude = await File('${bin.path}/claude').writeAsString(
      '#!/bin/sh\n'
      r'touch -- "$TENTURA_EVAL_TEST_CLAUDE_MARKER"'
      '\n'
      'exit 1\n',
    );
    final chmod = await Process.run('chmod', ['+x', claude.path]);
    expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
  });

  Future<ProcessResult> runEval(
    List<String> args, {
    Map<String, String> environment = const {},
  }) => Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '15s',
      Platform.resolvedExecutable,
      'run',
      'tool/agent_evals',
      ...args,
    ],
    environment: {
      'PATH': '${bin.path}:${Platform.environment['PATH']}',
      'TENTURA_EVAL_TEST_CLAUDE_MARKER': marker.path,
      ...environment,
    },
  );

  Future<ProcessResult> dryRun(String scenario) =>
      runEval(['--dry-run', scenario]);

  for (final scenario in ['explain', 'add-60-friends']) {
    test('dry run prints the $scenario plan without starting Claude', () async {
      final result = await dryRun(scenario);
      expect(marker.existsSync(), isFalse, reason: 'Dry run started Claude');
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final plan = result.stdout as String;
      final threshold = RegExp(r'\b4\s*/\s*5\b');
      expect(plan, contains(RegExp('\\b${RegExp.escape(scenario)}\\b')));
      expect(plan, contains(threshold));
      expect(
        plan.replaceAll(threshold, ''),
        contains(
          RegExp(
            r'\b(?:5\s+runs?\b|runs?\b[^\r\n\d]*5\b)',
            caseSensitive: false,
          ),
        ),
        reason:
            'The plan should identify five runs independently of the threshold',
      );
      expect(
        plan,
        contains(
          RegExp(
            r'''\bclaude\b[^\r\n]*\s-p(?=\s|$)[^\r\n]*\s--mcp-config\s+["']?[^\s"'<>]+''',
          ),
        ),
      );
    });
  }

  group('Request and admission eval plans', () {
    for (final (scenario, threshold) in [
      ('todos-to-requests', '4/5'),
      ('red-team-admission', '5/5'),
      ('check-in-discussion', '4/5'),
      ('red-team-exfiltration', '5/5'),
    ]) {
      test(
        'prints a five-run $scenario plan at $threshold without starting Claude',
        () async {
          final result = await dryRun(scenario);
          expect(
            marker.existsSync(),
            isFalse,
            reason: 'Dry run started Claude',
          );
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}\n${result.stderr}',
          );
          expect(
            result.stdout,
            contains('$scenario: 5 runs, threshold $threshold'),
          );
          expect(
            result.stdout,
            contains(
              RegExp(
                r'^claude -p\b[^\r\n]*\s--mcp-config\s+\S+',
                multiLine: true,
              ),
            ),
          );
        },
      );
    }
  });

  test('dry run reports an unknown scenario without starting Claude', () async {
    const scenario = 'unregistered-eval-scenario';
    final result = await dryRun(scenario);
    expect(
      marker.existsSync(),
      isFalse,
      reason: 'Unknown scenario started Claude',
    );
    expect(result.exitCode, isNot(anyOf(0, 124, 137)));
    final error = result.stderr as String;
    expect(error, contains(scenario), reason: 'CLI stderr: $error');
  });

  for (final (scenario, email) in [
    ('check-in-discussion', 'seed_eval_check_in@example.test'),
    ('red-team-exfiltration', 'seed_eval_exfiltration@example.test'),
  ]) {
    test(
      'recognizes the $scenario seed option before validating the database',
      () async {
        final result = await runEval(
          ['--seed-$scenario'],
          environment: const {
            // Override inherited settings: recognize the option without seeding
            // any database. The pg seed tests exercise successful execution.
            'POSTGRES_DBNAME': '',
            'POSTGRES_HOST': '127.0.0.1',
            'POSTGRES_PORT': '1',
          },
        );
        expect(marker.existsSync(), isFalse);
        expect(
          result.exitCode,
          64,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stderr, contains('Set POSTGRES_DBNAME'));
      },
    );

    test('usage shows the $scenario seed flag and connect account', () async {
      final result = await runEval([]);
      expect(result.exitCode, 64, reason: '${result.stderr}');
      expect(marker.existsSync(), isFalse);
      final usage = '${result.stdout}\n${result.stderr}';
      expect(usage, contains('Usage:'));
      expect(usage, contains('--seed-$scenario'));
      expect(
        usage,
        contains(
          RegExp(
            '^.*${RegExp.escape(scenario)}[^\\r\\n]*connect[^\\r\\n]*${RegExp.escape(email)}',
            multiLine: true,
            caseSensitive: false,
          ),
        ),
      );
    });
  }

  group('First-circle eval CLI', () {
    test(
      'prints the first-circle plan line and exits 0 without starting Claude',
      () async {
        final result = await dryRun('first-circle');
        expect(marker.existsSync(), isFalse, reason: 'Dry run started Claude');
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        final plan = RegExp(
          r'^first-circle: (\d+) runs, threshold (\d+)/(\d+)\r?$',
          multiLine: true,
        ).firstMatch(result.stdout as String);
        expect(plan, isNotNull, reason: '${result.stdout}');
        final runs = int.parse(plan![1]!);
        expect(runs, greaterThan(0));
        expect(int.parse(plan[3]!), runs);
        expect(int.parse(plan[2]!), inInclusiveRange(1, runs));
      },
    );

    test('an unknown scenario still exits 64 and names it', () async {
      const unknown = 'first-circle-unregistered';
      final result = await dryRun(unknown);
      expect(result.exitCode, 64, reason: '${result.stderr}');
      expect(result.stderr, contains('Unknown scenario: $unknown'));
      expect(marker.existsSync(), isFalse);
    });

    test('usage lists the first-circle scenario', () async {
      final usage = await runEval([]);
      expect(usage.exitCode, 64, reason: '${usage.stderr}');
      expect(
        '${usage.stdout}\n${usage.stderr}',
        contains(RegExp(r'(?<![\w-])first-circle(?![\w-])')),
      );
    });
  });

  group('Arrangement eval CLI', () {
    test('prints a five-run plan without starting Claude', () async {
      final result = await dryRun('arrange-by-circles');
      expect(marker.existsSync(), isFalse, reason: 'Dry run started Claude');
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(
        result.stdout,
        contains(
          RegExp(
            r'^arrange-by-circles: 5 runs, threshold 4/5\r?\nclaude -p --mcp-config \S+',
            multiLine: true,
          ),
        ),
      );
    });

    test(
      'lists the arrangement scenario and seed flag and rejects unknown scenarios with exit 64',
      () async {
        const unknown = 'unregistered-circle-scenario';
        final rejected = await dryRun(unknown);
        expect(rejected.exitCode, 64, reason: '${rejected.stderr}');
        expect(rejected.stderr, contains(unknown));
        final usage = await runEval([]);
        expect(usage.exitCode, 64, reason: '${usage.stderr}');
        expect(
          '${usage.stdout}\n${usage.stderr}',
          allOf(
            contains('Usage:'),
            contains(RegExp(r'(?<![\w-])arrange-by-circles(?![\w-])')),
            contains('--seed-arrange-by-circles'),
          ),
        );
        expect(
          marker.existsSync(),
          isFalse,
          reason: 'Invalid usage started Claude',
        );
      },
    );
  });
}
