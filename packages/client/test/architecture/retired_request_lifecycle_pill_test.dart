@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the retired lifecycle pill has no definitions or callers', () {
    final lib = Directory('lib/features').existsSync()
        ? Directory('lib')
        : Directory('packages/client/lib');
    final retiredNames = RegExp(r'\b(?:BeaconCardPill|_LifecyclePill)\b');
    final references = <String>[];
    for (final entity in lib.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final (index, line) in entity.readAsLinesSync().indexed) {
        final match = retiredNames.firstMatch(line);
        if (match != null) {
          references.add('${entity.path}:${index + 1}: ${match[0]}');
        }
      }
    }
    expect(references..sort(), isEmpty);
  });
}
