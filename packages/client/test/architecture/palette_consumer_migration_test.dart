@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'palette consumer migration updates outline users and reuses design classes',
    () async {
      Future<ProcessResult> git(List<String> args) =>
          Process.run('git', args, workingDirectory: '../..');

      String? base;
      for (final reference in ['refs/heads/main', 'refs/remotes/origin/main']) {
        final lookup = await git([
          'rev-parse',
          '--verify',
          '--quiet',
          reference,
        ]);
        if (lookup.exitCode == 0) {
          base = (lookup.stdout as String).trim();
          break;
        }
      }
      if (base == null) {
        final shallow = await git(['rev-parse', '--is-shallow-repository']);
        expect(shallow.exitCode, 0, reason: shallow.stderr.toString());
        if ((shallow.stdout as String).trim() == 'true') {
          markTestSkipped(
            'Palette migration audit requires a main comparison ref',
          );
          return;
        }
        fail('Palette migration audit requires a main comparison ref');
      }

      final result = await Process.run(
        'bash',
        [
          'packages/client/test/design_system/check_palette_consumer_migration.sh',
          base,
        ],
        workingDirectory: '../..',
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    },
  );
}
