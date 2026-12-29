import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/client_retirement_scan.dart';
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
    'Without retired capabilities, matching catalogs keep disclosure, setup and clear-search copy',
    () {
      final en = _messages('en');
      final ru = _messages('ru');
      expect(en.keys, unorderedEquals(ru.keys));
      for (final (english, russian) in [
        (
          'People who can see you and this Request will see by name that you forwarded it.',
          'Те, кому видны ваш профиль и этот запрос, увидят, что его переслали именно вы.',
        ),
        ('What can {name} help with?', 'С чем может помочь {name}?'),
        ('Clear search', 'Очистить поиск'),
      ]) {
        expect(
          en.keys.any((key) => en[key] == english && ru[key] == russian),
          isTrue,
          reason: english,
        );
      }
      expect({...en.keys, ...ru.keys}.where(retiredMessage.hasMatch), isEmpty);
    },
  );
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
      final key = en.keys.singleWhere(
        (key) => en[key] == forwardVisibilityCopy,
      );
      expect(
        ru[key],
        'Те, кому видны ваш профиль и этот запрос, увидят, что его переслали именно вы.',
      );
      expect(en.values, isNot(contains(visibilityLinkEn)));
      expect(ru.values, isNot(contains(visibilityLinkRu)));
      for (final text in en.values.whereType<String>()) {
        expect(text.toLowerCase(), isNot(contains('someone in your network')));
        expect(text.toLowerCase(), isNot(contains('a request you cannot see')));
      }
    },
  );
}
