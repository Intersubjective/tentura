@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final repoRoot = Directory('../..').absolute.path;

  test('the custom lint gate ratchets analyzer diagnostics per rule', () async {
    final result = await Process.run('bash', [
      'scripts/test_check_custom_lints_ratchet.sh',
    ], workingDirectory: repoRoot);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test(
    'the widget report lists added and removed widgets and reuse matches',
    () async {
      final result = await Process.run('python3', [
        '-B',
        '-m',
        'unittest',
        'scripts/test_new_widgets_report.py',
      ], workingDirectory: repoRoot);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    },
  );

  test('the Verify section points contributors to the widget report', () {
    final guidance = File('$repoRoot/AGENTS.md').readAsStringSync();
    final verify = RegExp(
      r'^## Verify[ \t]*\r?$([\s\S]*?)(?=^#{1,2} |(?![\s\S]))',
      multiLine: true,
    ).firstMatch(guidance);
    expect(verify, isNotNull, reason: 'AGENTS.md must have a Verify section');
    expect(verify!.group(1), matches(r'\bnew_widgets_report\.py\b'));
  });

  test(
    'the checked-in custom lint baseline has a count for each listed rule',
    () async {
      final rules = await Process.run('bash', [
        'scripts/check-custom-lints.sh',
        '--print-rules',
      ], workingDirectory: repoRoot);
      expect(rules.exitCode, 0, reason: '${rules.stdout}\n${rules.stderr}');
      final knownRules = (rules.stdout as String).trim().split('|').toSet();
      final rows = File('$repoRoot/scripts/custom-lint-baseline.txt')
          .readAsLinesSync()
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'));
      final invalid = rows.where((row) {
        final fields = row.split(RegExp(r'\s+'));
        return fields.length != 3 ||
            fields[0] != 'packages/client' ||
            !knownRules.contains(fields[1]) ||
            !RegExp(r'^\d+$').hasMatch(fields[2]);
      });
      expect(
        invalid,
        isEmpty,
        reason: 'Expected packages/client <known rule> <count>',
      );
    },
  );

  // CI already runs both package analyzer gates through check-analysis.sh.
  test(
    'the real client and server custom lint gates pass on the checkout',
    () async {
      final failures = <String>[];
      for (final package in ['packages/client', 'packages/server']) {
        final gate = await Process.run('env', [
          '-u',
          'TENTURA_ANALYZER_OUTPUT',
          '-u',
          'TENTURA_ANALYZER_STATUS',
          'bash',
          'scripts/check-custom-lints.sh',
          package,
        ], workingDirectory: repoRoot);
        if (gate.exitCode != 0) {
          failures.add(
            '$package (exit ${gate.exitCode})\n${gate.stdout}\n${gate.stderr}',
          );
        }
      }
      expect(failures, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 10)),
    tags: ['toolchain'],
  );
}
