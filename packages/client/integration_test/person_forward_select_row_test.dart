import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Tapping a Request to forward checks its radio and announces selection',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('forward-person'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('ru');
      final title = uniqueRequestTitle('Перевезти вещи');
      await createPublishedBeacon(title: title);
      // With one Request to send, it would be checked from the start.
      await createPublishedBeacon(title: uniqueRequestTitle('Полить цветы'));
      await goToDeepLink(tester, '$kPathForwardPerson/${fixture.helperUserId}');

      final screen = find.byType(PersonForwardScreen);
      final request = find.descendant(of: screen, matching: find.text(title));
      final unchecked = find.descendant(
        of: screen,
        matching: find.byIcon(Icons.radio_button_unchecked),
      );
      final checked = find.descendant(
        of: screen,
        matching: find.byIcon(Icons.radio_button_checked),
      );
      await pumpUntilVisible(tester, request);
      expect(unchecked, findsNWidgets(2));
      expect(checked, findsNothing);
      await tester.ensureVisible(request);
      await tester.tap(request);
      await pumpUntilVisible(tester, checked);
      expect(unchecked, findsOneWidget);

      final row = find.ancestor(
        of: request,
        matching: find.byType(BeaconCardShell),
      );
      final bodySemantics = find.descendant(
        of: row,
        matching: find.ancestor(of: request, matching: find.byType(Semantics)),
      );
      expect(bodySemantics, findsWidgets);
      expect(
        tester
            .widgetList<Semantics>(bodySemantics)
            .any(
              (widget) =>
                  tester
                      .getSemantics(find.byWidget(widget))
                      .flagsCollection
                      .isSelected ==
                  Tristate.isTrue,
            ),
        isTrue,
        reason:
            'Assistive technology should announce the tapped Request as selected.',
      );
    },
  );
}
