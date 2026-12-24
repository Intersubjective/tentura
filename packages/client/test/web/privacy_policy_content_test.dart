@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final path in [
    '../../docs/legal/privacy.md',
    '../landing/privacy.html',
  ]) {
    test('$path discloses the optional generic weekly statement review digest', () {
      final paragraphs = File(path)
          .readAsStringSync()
          .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
          .split(RegExp(r'\n\s*\n|</(?:p|li|tr)>'))
          .map(
            (text) => text
                .replaceAll(RegExp('<[^>]*>'), ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .toLowerCase(),
          );
      final disclosure = paragraphs
          .where(
            (text) =>
                text.contains('statement') &&
                text.contains('review') &&
                RegExp('digest|summar|email').hasMatch(text),
          )
          .join(' ');
      expect(disclosure, isNotEmpty, reason: 'Explain the review email');
      expect(
        disclosure,
        matches(
          'opt[ -]?in|opt into|only (?:if|when) you|off by default|enable it|choose to receive',
        ),
      );
      expect(
        disclosure,
        matches(
          '(?:at most|no more (?:often )?than|up to|limited to) (?:weekly|(?:one|once)(?: [a-z]+){0,4} (?:week|7 days|seven days))|once (?:a|per) week',
        ),
      );
      expect(
        disclosure,
        matches(
          'generic|no (?:names|details|personal)|without (?:names|details|identif)|does not (?:include|contain|identify|name)',
        ),
      );
    });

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
