import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/search_field_expectations.dart';

void main() {
  for (final size in [const Size(375, 667), const Size(1440, 900)]) {
    testWidgets(
      '#1646: clear control stays mounted but hidden when empty at ${size.width.toInt()} px',
      (tester) async {
        final l10n = lookupL10n(const Locale('en'));
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: Scaffold(
                body: TenturaSearchField(
                  controller: controller,
                  hintText: l10n.friendsPeopleSearch,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        final field = find.byType(TenturaSearchField);
        final clear = find.descendant(
          of: field,
          matching: find.byIcon(Icons.clear),
        );
        expect(clear.hitTestable(), findsNothing);
        final journey = SearchClearJourney(tester, field)..expectReset();
        controller.text = 'ada';
        await tester.pump();
        expect(clear.hitTestable(), findsOneWidget);
        await journey.tap();
        journey.expectReset();
      },
    );
  }
}
