import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('server release suites each check terminology and the floor once', () {
    final releaseFiles = Directory('test').listSync().whereType<File>().where(
      (file) =>
          file.path.endsWith('_release_test.dart') ||
          file.uri.pathSegments.last == 'client_release_cutover_test.dart',
    );
    final sources = {
      for (final file in releaseFiles) file.path: file.readAsStringSync(),
    };
    for (final assertion in [
      'expectShippedClientMeetsServerMinimum()',
      'Env().minClientVersion, kDefaultMinClientVersion',
      'phantom|фантом',
    ]) {
      final coverage = [
        for (final MapEntry(:key, :value) in sources.entries)
          if (value.contains(assertion)) key,
      ];
      expect(coverage, hasLength(1), reason: assertion);
    }
  });
}
