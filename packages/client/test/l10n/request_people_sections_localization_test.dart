@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const messages = {
    'en': {
      'requestOffersToReviewSection': 'Offers to review',
      'requestHelpersSection': 'Helpers',
      'requestShowAll': 'Show all',
      'requestShowInField': 'Show in Field',
    },
    'ru': {
      'requestOffersToReviewSection': 'Отклики',
      'requestHelpersSection': 'Помощники',
      'requestShowAll': 'Показать все',
      'requestShowInField': 'Показать в Поле',
    },
  };

  for (final MapEntry(key: locale, value: expected) in messages.entries) {
    test('People section headings and actions use the $locale catalog', () {
      final catalog =
          jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
              as Map<String, dynamic>;
      expect({for (final key in expected.keys) key: catalog[key]}, expected);
    });
  }
}
