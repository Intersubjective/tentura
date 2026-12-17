import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/transparency_hint_expectations.dart';

Map<String, dynamic> _messages(String locale) {
  final arb =
      jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
          as Map<String, dynamic>;
  return Map.fromEntries(
    arb.entries.where((entry) => !entry.key.startsWith('@')),
  );
}

void main() {
  test(
    'confirmation attribution has distinct English and Russian option labels',
    () {
      final en = _messages('en');
      final ru = _messages('ru');
      final translations = <String>{};
      for (final copy in confirmationAttributionOptions) {
        final keys = en.keys.where(
          (key) =>
              (key.startsWith('closure') || key.startsWith('helpTag')) &&
              en[key] == copy,
        );
        expect(keys, isNotEmpty, reason: 'English ARB: $copy');
        for (final key in keys) {
          expect(en[key], allOf(equals(copy), isNotEmpty), reason: 'EN: $key');
          expect(ru[key], isA<String>(), reason: 'RU: $key');
          final translation = (ru[key] as String).trim();
          expect(translation, isNotEmpty, reason: 'RU: $key');
          expect(translation, isNot(en[key]), reason: 'RU: $key');
          expect(translation, contains(RegExp('[А-Яа-яЁё]')), reason: key);
          translations.add(translation);
        }
      }
      expect(translations, hasLength(2));
    },
  );

  test(
    'anonymous confirmation disclosure has matching English and Russian copy',
    () {
      final en = _messages('en');
      final ru = _messages('ru');
      final keys = en.keys.where(
        (key) => en[key] == anonymousConfirmationVisibilityCopy,
      );
      expect(
        keys,
        isNotEmpty,
        reason:
            'Missing English disclosure copy: '
            '$anonymousConfirmationVisibilityCopy',
      );
      for (final key in keys) {
        expect(
          ru[key],
          anonymousConfirmationVisibilityCopyRu,
          reason: 'RU: $key',
        );
      }
    },
  );

  test(
    'the forward and confirmation disclosure catalogs have complete EN and RU copy',
    () {
      final en = _messages('en');
      final ru = _messages('ru');
      // Whole-catalog parity also checks every additional key for the sheet,
      // without prescribing names or how its explanation is split into keys.
      expect(
        en.keys.toSet().difference(ru.keys.toSet()),
        isEmpty,
        reason: 'English keys missing in the Russian catalog',
      );
      expect(
        ru.keys.toSet().difference(en.keys.toSet()),
        isEmpty,
        reason: 'Russian keys missing in the English catalog',
      );

      final explanation = en.values.whereType<String>().where((text) {
        final lower = text.toLowerCase();
        return lower.contains('someone in your network') ||
            lower.contains('a request you cannot see');
      });
      final sheetCopy = explanation.join(' ').toLowerCase();
      expect(sheetCopy, contains('someone in your network'));
      expect(sheetCopy, contains('a request you cannot see'));

      for (final copy in [
        forwardVisibilityCopy,
        confirmationVisibilityCopy,
        visibilityLinkEn,
        ...explanation,
      ]) {
        final keys = en.keys.where((key) => en[key] == copy);
        expect(
          keys,
          isNotEmpty,
          reason: 'Missing English disclosure copy: $copy',
        );
        for (final key in keys) {
          expect(ru[key], isA<String>());
          expect((ru[key] as String).trim(), isNotEmpty, reason: key);
          expect(ru[key], isNot(copy), reason: key);
          if (copy == visibilityLinkEn) expect(ru[key], visibilityLinkRu);
        }
      }
    },
  );
}
