@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// In-repo registry for the Alloy migration-scope verification check.
const _verificationRegistryPath = 'scripts/alloy-required-verification-checks.json';
const _verificationRegistryKey = 'tentura-ma0nh';

const _scopeScript = 'scripts/check-access-plan-migration-scope.sh';

final _repoRoot = Directory('../..').absolute;

Map<String, Object?> _readRequiredVerificationEntry() {
  final file = File('${_repoRoot.path}/$_verificationRegistryPath');
  expect(file.existsSync(), isTrue);
  final registry = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final entry = registry[_verificationRegistryKey];
  expect(
    entry,
    isNotNull,
    reason:
        'Registry must define migration-scope verification under '
        '$_verificationRegistryKey.',
  );
  return entry! as Map<String, Object?>;
}

void main() {
  test('tab-separated git name-status is covered by the scope self-test', () async {
    final result = await Process.run('bash', [
      'scripts/test_check_access_plan_migration_scope.sh',
    ], workingDirectory: _repoRoot.path);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  group('access-plan migration-scope Alloy verification', () {
    test('registry points at the bash scope script', () {
      final entry = _readRequiredVerificationEntry();
      expect(entry['executor'], _scopeScript);
      expect(entry['cwd'], '.');

      final script = File('${_repoRoot.path}/$_scopeScript');
      expect(script.existsSync(), isTrue);
      final body = script.readAsStringSync();
      expect(
        body,
        isNot(contains(r"grep -qE '^A\t")),
        reason:
            'Use literal tabs or full-string compare; ERE tab in single '
            'quotes does not match git diff --name-status.',
      );
    });

    test('scope script is executable in git', () {
      final result = Process.runSync(
        'git',
        ['ls-files', '-s', '--', _scopeScript],
        workingDirectory: _repoRoot.path,
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final mode = (result.stdout as String).trim().split(' ').first;
      expect(mode, '100755', reason: 'Alloy invokes ./scripts/... without bash');
    });
  });
}
