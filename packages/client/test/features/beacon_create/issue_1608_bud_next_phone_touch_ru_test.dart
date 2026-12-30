// Refs #1608: Post-bud «Далее» bottom bar at 375×667 RU.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';

import '../../support/min_interactive_hit.dart';
import '../../support/phone_surface.dart';
import 'post_bud_fakes.dart';

void main() {
  testWidgets(
    'RU phone: bud «Далее» meets 48 dp and advances on a top-edge tap',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);

      final h = BudHarness(parent: budPost());
      await pumpBudCreateScreen(
        tester,
        h,
        locale: const Locale('ru'),
        surface: kPhoneSurface,
      );

      final next = find.byKey(const Key('PostBud.NextButton'));
      expectMinInteractiveHit(tester, next);
      await tapNearTopEdge(tester, next);
      await settleBud(tester);
      expect(find.byType(ForwardRecipientPicker), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RU phone: bud «Далее» advances on a bottom-edge tap',
    (tester) async {
      await usePhoneSurface(tester);

      final h = BudHarness(parent: budPost());
      await pumpBudCreateScreen(
        tester,
        h,
        locale: const Locale('ru'),
        surface: kPhoneSurface,
      );

      final next = find.byKey(const Key('PostBud.NextButton'));
      await tapNearBottomEdge(tester, next);
      await settleBud(tester);
      expect(find.byType(ForwardRecipientPicker), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
