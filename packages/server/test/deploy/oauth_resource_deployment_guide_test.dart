@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'the deploy guide does not require manually inserting an OAuth resource',
    () {
      final guide = File('../../docs/production-deploy.md').readAsStringSync();
      final manualInsert = RegExp(
        r'\bINSERT\s+INTO\s+public\.oauth_resource\b',
        caseSensitive: false,
      ).firstMatch(guide);
      expect(manualInsert?.group(0), isNull);
    },
  );
}
