import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/contact_badge_legend.dart';

import '../support/profile_reach_arb.dart';

void main() {
  group('Reach text localization', () {
    test('English and Russian use the same renamed profile messages', () {
      final translations = {
        for (final locale in ['en', 'ru']) locale: profileAppMessages(locale),
      };
      final legacyKeys = {
        for (final entry in translations.entries)
          entry.key: entry.value.keys.where(
            (key) => key.contains(
              'profile'
              'Eye',
            ),
          ),
      };
      expect(legacyKeys, {'en': isEmpty, 'ru': isEmpty});
      Set<String> reachKeys(String locale) => translations[locale]!.keys
          .where((key) => key.startsWith('profileReach'))
          .toSet();
      expect(
        reachKeys('ru'),
        containsAll(['profileReachOpen', 'profileReachClosed']),
      );
      expect(reachKeys('en'), unorderedEquals(reachKeys('ru')));
      for (final entry in translations.entries) {
        for (final key in reachKeys(entry.key)) {
          expect(
            entry.value[key],
            isA<String>().having(
              (text) => text.trim(),
              'translation',
              isNotEmpty,
            ),
            reason: '${entry.key} needs a translation for $key',
          );
        }
      }
    });

    for (final language in ['ru', 'en']) {
      testWidgets(
        'the compact rating legend displays the $language reach translations',
        (
          tester,
        ) async {
          final messages = profileAppMessages(language);
          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(language),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: const Scaffold(body: ContactBadgeLegend(compact: true)),
            ),
          );
          await tester.pumpAndSettle();
          final rendered = tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byType(ContactBadgeLegend),
                  matching: find.byType(Text),
                ),
              )
              .map((text) => text.data ?? text.textSpan?.toPlainText())
              .toList();
          expect(
            rendered,
            containsAll([
              isA<String>().having(
                (text) => text,
                'open label',
                messages['profileReachOpen'],
              ),
              isA<String>().having(
                (text) => text,
                'closed label',
                messages['profileReachClosed'],
              ),
            ]),
            reason:
                'Both compact labels must come from the renamed ARB messages',
          );
        },
      );
    }
  });
}
