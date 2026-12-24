@Tags(['toolchain'])
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'an explicitly selected toolchain suite can execute the Dart SDK',
    () async {
      final sdk = await Process.run('dart', ['--version']);
      expect(sdk.exitCode, 0, reason: sdk.stderr.toString());
      expect(
        '${sdk.stdout}${sdk.stderr}',
        contains(Platform.version.split(' ').first),
      );
    },
  );
}
