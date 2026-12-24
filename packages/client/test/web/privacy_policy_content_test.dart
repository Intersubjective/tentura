@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final path in [
    '../../docs/legal/privacy.md',
    '../landing/privacy.html',
  ]) {
    test('$path preserves the Maps, location, and Firebase disclosures', () {
      final policy = File(path).readAsStringSync();
      expect(
        policy,
        contains(
          'We load the Google Maps integration only after you choose the location feature',
        ),
      );
      expect(
        policy,
        contains('We request device location only when you choose to use it'),
      );
      final firebaseRows = policy
          .split('\n')
          .where(
            (line) => line.contains(
              'Firebase Cloud Messaging and associated delivery services',
            ),
          );
      expect(firebaseRows, hasLength(1));
      expect(
        firebaseRows.single,
        contains('only after you allow notifications'),
      );
    });
  }
}
