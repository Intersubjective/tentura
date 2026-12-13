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

  Future<ProcessResult> dryRun(String scenario) => Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '15s',
      Platform.resolvedExecutable,
      'run',
      'tool/agent_evals',
      '--dry-run',
      scenario,
    ],
    environment: {
      'PATH': '${bin.path}:${Platform.environment['PATH']}',
      'TENTURA_EVAL_TEST_CLAUDE_MARKER': marker.path,
    },
  );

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
}
