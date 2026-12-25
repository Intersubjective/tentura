@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

/// The forward-quieting setting has no server-wide default: only a user's saved
/// choice counts. Shipped migrations and history docs still record the old one.
const _historyPaths = [
  ':!packages/server/lib/data/database/migration',
  ':!docs/plans',
  ':!docs/archive',
];

void main() {
  test(
    'nothing names the removed environment variable or its setting',
    () async {
      // Split so that this file does not match its own search.
      const variable =
          'TRUST_'
          'NOISY_WALL_ENABLED';
      const field =
          'trustNoisy'
          'WallEnabled';
      expect(await _references('$variable|$field', _historyPaths), isEmpty);
    },
  );

  test(
    'nothing outside tests reads or writes the removed trust_config key',
    () async {
      // The key is always a quoted literal or qualified by its table. The
      // user_trust_preference column of the same name is neither. Tests may name
      // the key to build and check the upgrade.
      const key = 'noisy_wall_enabled';
      expect(
        await _references(
          '["\'`]$key["\'`]|trust_config\\.$key',
          [..._historyPaths, ':!packages/*/test/*'],
        ),
        isEmpty,
      );
    },
  );
}

/// `file:line:text` of every match in the working tree, new files included.
Future<List<String>> _references(String pattern, List<String> excluded) async {
  final result = await Process.run(
    'git',
    ['grep', '--untracked', '-nIE', pattern, '--', '.', ...excluded],
    workingDirectory: Directory.current.parent.parent.path,
  );
  // 0: matches, 1: none; anything else means the search did not run.
  expect(result.exitCode, anyOf(0, 1), reason: '${result.stderr}');
  return '${result.stdout}'.split('\n').where((l) => l.isNotEmpty).toList();
}
