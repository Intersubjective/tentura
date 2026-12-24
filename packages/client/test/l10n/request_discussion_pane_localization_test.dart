@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  const messages = {
    'en': {
      'requestDiscussionPaneTitle': 'Discussion',
      'requestDiscussionOnlyYou': 'Only you so far',
    },
    'ru': {
      'requestDiscussionPaneTitle': 'Обсуждение',
      'requestDiscussionOnlyYou': 'Пока только вы',
    },
  };

  for (final MapEntry(key: language, value: expected) in messages.entries) {
    test('The $language catalog supplies both Discussion pane messages', () {
      final catalog =
          jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
              as Map<String, dynamic>;
      expect(
        {for (final key in expected.keys) key: catalog[key]},
        expected,
      );
    });

    test(
      'Generated $language localization exposes both Discussion pane messages',
      () async {
        final l10n = await L10n.delegate.load(Locale(language));
        expect({
          'requestDiscussionPaneTitle': l10n.requestDiscussionPaneTitle,
          'requestDiscussionOnlyYou': l10n.requestDiscussionOnlyYou,
        }, expected);
      },
    );
  }
}
