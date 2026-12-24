import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'right-click and long-press open a People row menu at the pointer',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('people-row-menu'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await goToPath(tester, kPathNetwork);
      final row = find.byWidgetPredicate(
        (widget) =>
            widget is NetworkPersonCard &&
            widget.profile.id == fixture.helperUserId,
      );
      await pumpUntilVisible(tester, row, label: 'the known person in People');
      await tester.ensureVisible(row);
      await pumpSettleBounded(tester);
      final context = tester.element(row);
      final copy = L10n.of(context)!;
      final bounds = tester.getRect(row);
      final overlay = tester.getRect(find.byType(Overlay).first);
      final point = Offset(overlay.center.dx + 40, bounds.center.dy);
      expect(bounds.contains(point), isTrue);
      final tag = find.text(copy.peopleTagsAddToTag);
      final newTag = find.widgetWithText(ListTile, copy.peopleTagsNewTag);
      final origins = <Offset>[];

      for (final longPress in [false, true]) {
        if (longPress) {
          await tester.longPressAt(point);
        } else {
          await tester.tapAt(
            point,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        }
        await pumpUntilVisible(
          tester,
          tag,
          label: longPress
              ? 'long-press person menu'
              : 'right-click person menu',
        );
        await pumpSettleBounded(tester);
        final menu = find
            .ancestor(of: tag, matching: find.byType(Material))
            .first;
        final size = tester.getSize(menu);
        expect(
          overlay.deflate(8).contains(point + size.bottomRight(Offset.zero)),
          isTrue,
        );
        origins.add(tester.getTopLeft(menu));
        expect(newTag, findsNothing);
        await tapAndSettle(tester, tag);
        await pumpUntilVisible(tester, newTag, label: 'the Add to tag sheet');
        expect(tag, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpSettleBounded(tester);
        await tester.pump(kTenturaSheetCloseTapShield);
        expect(newTag, findsNothing);
        expect(tag, findsNothing);
      }
      expect(
        origins,
        everyElement(
          predicate<Offset>(
            (origin) => (origin - point).distance < 1,
            'is at the pointer $point',
          ),
        ),
      );
    },
  );
}
