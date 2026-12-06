@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('client code and tests have no retired avatar decoration API', () {
    // Split the retired identifiers so this source scan does not match itself.
    final retired = RegExp(
      r'\b(?:withContact'
      'Badge|overlay'
      'Badge|kTenturaAvatar'
      r'BadgeMaxSize)\b',
    );
    final usages = <String>[];
    for (final directory in ['lib', 'test']) {
      for (final entity in Directory(directory).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (retired.hasMatch(lines[i])) {
            usages.add('${entity.path}:${i + 1}');
          }
        }
      }
    }
    expect(usages, isEmpty);
  });
}
