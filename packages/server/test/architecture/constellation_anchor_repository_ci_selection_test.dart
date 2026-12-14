@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

const _suite =
    'test/data/repository/constellation_anchor_repository_pg_test.dart';

void main() {
  test(
    'the constellation anchor repository stays out of non-pg CI and enters the multi-connection selection',
    () async {
      final nonPg = await Process.run('timeout', [
        '--kill-after=5s',
        '90s',
        Platform.resolvedExecutable,
        'test',
        '--exclude-tags',
        'pg,toolchain,web-build',
        _suite,
      ]);
      expect(nonPg.exitCode, 79, reason: '${nonPg.stdout}\n${nonPg.stderr}');

      final header = File(_suite).readAsStringSync().split('library;').first;
      final libraryTags = RegExp(
        r'@Tags\(\s*\[([^\]]*)\]\s*\)',
      ).firstMatch(header)?.group(1);
      for (final tag in ['pg', 'mr', 'multi-connection']) {
        final selection = await Process.run('python3', [
          '../../scripts/ci_select_tests.py',
          'test',
          '--tag',
          tag,
        ]);
        expect(selection.exitCode, 0, reason: '${selection.stderr}');
        expect(
          (selection.stdout as String).split('\n'),
          contains(_suite),
          reason: 'Expected the suite in the $tag selection.',
        );
        expect(
          libraryTags,
          contains("'$tag'"),
          reason: 'Expected $tag at library scope.',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
