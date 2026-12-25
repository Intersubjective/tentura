import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/features/profile/ui/screen/profile_screen.dart';

import '../../../support/my_facts_app_harness.dart';

void main() {
  setUpAll(initializeDateFormatting);

  for (final size in const [Size(375, 667), Size(1440, 900)]) {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'the own profile opens «${myFactsLabel(locale)}» and Back returns, at '
        '${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          final label = myFactsLabel(locale);
          final wire = await SavedFactsWire.start(
            tester,
            rows: [savedRow('Fsaved0000001', 'Shed code 4471')],
          );
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: size,
            locale: locale,
          );
          expect(myFactsEntry(locale), findsOneWidget);
          expect(find.text(label), findsOneWidget);
          expect(tester.takeException(), isNull);

          await openMyFacts(tester, locale: locale);

          expect(
            myFactsEntry(locale).hitTestable(),
            findsNothing,
            reason: 'the opened screen is in front of the profile menu',
          );
          expect(find.text(label), findsWidgets, reason: 'the screen title');
          expect(find.text('Shed code 4471'), findsOneWidget);
          expect(tester.takeException(), isNull);

          final back = find.byTooltip(
            MaterialLocalizations.of(
              tester.element(find.text('Shed code 4471')),
            ).backButtonTooltip,
          );
          expect(back, findsOneWidget);
          await tester.tap(back);
          await tester.pumpAndSettle();

          expect(find.byType(ProfileScreen), findsOneWidget);
          expect(myFactsEntry(locale), findsOneWidget);
          expect(find.text('Shed code 4471'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
