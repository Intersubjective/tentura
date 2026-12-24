@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

const _registryPath = 'scripts/alloy-required-verification-checks.json';
const _registryKey = 'tentura-y05fe';
const _executor = 'scripts/run-alloy-pass-gate-tentura-y05fe.sh';
const _layoutTest =
    'packages/client/test/features/invite_genealogy/invite_genealogy_title_layout_test.dart';

final _repoRoot = Directory('../..').absolute;

Map<String, Object?> _readPassGateEntry() {
  final file = File('${_repoRoot.path}/$_registryPath');
  expect(file.existsSync(), isTrue);
  final registry = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final entry = registry[_registryKey];
  expect(entry, isNotNull);
  return entry! as Map<String, Object?>;
}

void main() {
  group('tentura-y05fe Alloy pass gate', () {
    late Map<String, Object?> entry;

    setUp(() {
      entry = _readPassGateEntry();
    });

    test('registry points at the in-place pass gate executor', () {
      expect(entry['cwd'], '.');
      expect(entry['executor'], _executor);
      expect(entry['argv'], isEmpty);
    });

    test('pass gate executor runs client-files in the primary checkout', () {
      final script = File('${_repoRoot.path}/$_executor');
      expect(script.existsSync(), isTrue);
      expect(
        Process.runSync('test', ['-x', script.path]).exitCode,
        0,
        reason: 'executor must be executable',
      );
      final body = script.readAsStringSync();
      expect(body, contains('exec scripts/run_tests.sh client-files'));
      expect(body, contains(_layoutTest));
      expect(
        RegExp(r'^\s*git archive\b', multiLine: true).hasMatch(body),
        isFalse,
      );
      expect(body, isNot(contains('mktemp -d /tmp/tentura-invite-baseline')));
    });
  });
}