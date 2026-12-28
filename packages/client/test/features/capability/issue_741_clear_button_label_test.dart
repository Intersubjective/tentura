import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/search_field_expectations.dart';
import 'issue_741_search_keeps_typing_test.dart'
    show capabilitySearchField, openEditLabelsSearch;

const _cases = [
  (Locale('en'), 'Clear search', 'Clear text'),
  (Locale('ru'), 'Очистить поиск', 'Удалить текст'),
];

void main() {
  for (final (locale, clear, stock) in _cases) {
    testWidgets('${locale.languageCode}: Edit labels Clear stays mounted and '
        'uses the localized tooltip', (tester) async {
      await openEditLabelsSearch(tester, locale, kPhoneSurface);
      final field = capabilitySearchField(lookupL10n(locale));
      final journey = SearchClearJourney(tester, field, label: clear);
      await tester.enterText(field, 'ab');
      await tester.pumpAndSettle();
      expect(find.byTooltip(clear), findsOneWidget);
      expect(find.byTooltip(stock), findsNothing);
      await journey.tap();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      journey.expectReset();
    });
  }
}
