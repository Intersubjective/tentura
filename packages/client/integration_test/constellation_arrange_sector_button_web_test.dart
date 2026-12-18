import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (size, scale) in const [
    (Size(375, 667), 2.0),
    (Size(390, 430), 1.0),
  ]) {
    testWidgets(
      'touch opens the sector preview for two selected contacts at $size with ${scale}x Russian text',
      (tester) async {
        final platform = tester.platformDispatcher
          ..textScaleFactorTestValue = scale;
        addTearDown(platform.clearTextScaleFactorTestValue);
        final (first, second) = await reloadFieldWithTwoContacts(
          tester,
          size,
          kLocalePreferenceRu,
        );
        final field = tester.element(find.byType(ConstellationBody));
        expect(MediaQuery.textScalerOf(field).scale(10), 10 * scale);
        readConstellationCubit(tester).dismissFieldHoldHint();
        await pumpSettleBounded(tester);

        Future<void> tapControl(Finder control) async {
          await pumpUntilVisible(tester, control.hitTestable());
          await tester.tap(control);
          await pumpSettleBounded(tester);
        }

        await tapControl(find.byKey(const Key('constellation.camera.arrange')));
        await tapControl(
          find.byKey(const Key('constellation.arranging.select')),
        );
        for (final contact in [second, first]) {
          await tapControl(
            find.byKey(TestIds.key(TestIds.graphNode(contact.graphNodeId))),
          );
        }

        final l10n = L10n.of(field)!;
        expect(find.text(l10n.constellationSelectionCount(2)), findsOneWidget);
        final arrange = find.byKey(
          const Key('constellation.selection.arrange'),
        );
        expect(
          find.descendant(
            of: arrange,
            matching: find.text(l10n.constellationArrangeSector),
          ),
          findsOneWidget,
        );
        final preview = find.byKey(const Key('constellation.sector.shape'));
        expect(preview, findsNothing);

        // Tap the action itself: using a hitTestable finder here would hide
        // the missed tap behind a setup timeout instead of testing its effect.
        final point = tester.getCenter(arrange);
        final hit = tester.hitTestOnBinding(point);
        await tester.tapAt(point);
        await pumpSettleBounded(tester);

        expect(
          preview,
          findsOneWidget,
          reason: 'Touch at $point should open the sector preview; hit $hit',
        );
      },
    );
  }
}
