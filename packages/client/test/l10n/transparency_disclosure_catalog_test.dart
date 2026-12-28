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
  test('offer and outcome privacy hints have English and Russian copy', () {
    final en = _messages('en');
    final ru = _messages('ru');
    expect(
      en['helpOfferProfileHint'],
      'This offer belongs to this Request. It won’t appear on your profile.',
    );
    expect(
      ru['helpOfferProfileHint'],
      'Это предложение помощи относится только к этому запросу. В профиле оно не появится.',
    );
    expect(
      en['closureOutcomePrivacyHint'],
      'Recording the outcome won’t publish a statement.',
    );
    expect(
      ru['closureOutcomePrivacyHint'],
      'Запись итога не приведёт к публикации высказывания.',
    );
  });

  test('closure has no named or anonymous confirmation copy', () {
    for (final locale in ['en', 'ru']) {
      final messages = _messages(locale);
      for (final key in [
        'closureAttributionShowName',
        'closureAttributionAnonymous',
        'helpTagVisibilityConfirmation',
        'helpTagVisibilityConfirmationAnonymous',
      ]) {
        expect(messages, isNot(contains(key)), reason: '$locale: $key');
      }
    }
  });

  test(
    'the forwarding disclosure has complete EN and RU copy',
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
