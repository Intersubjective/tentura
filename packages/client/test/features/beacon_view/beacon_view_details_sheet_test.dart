import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_details_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

void main() {
  for (final (size, compact) in [
    (const Size(390, 844), true),
    (const Size(1440, 900), false),
  ]) {
    testWidgets(
      'Details anchors to the ${compact ? 'bottom' : 'directional end'} and closes in a right-to-left layout',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        const description = 'Bring a folding ladder.';
        final beacon = Beacon.empty.copyWith(description: description);
        final l10n = lookupL10n(const Locale('en'));
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (_, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      showBeaconViewDetailsSheet(context, beacon: beacon),
                  child: Text(l10n.beaconDetailsSection),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text(l10n.beaconDetailsSection));
        await tester.pumpAndSettle();

        final sheet = find.byKey(TestIds.key(TestIds.beaconDetailsSheet));
        expect(sheet, findsOneWidget);
        final header = find.descendant(
          of: sheet,
          matching: find.byType(TenturaSheetHeader),
        );
        expect(
          find.descendant(
            of: header,
            matching: find.text(l10n.beaconDetailsSection),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text(description)),
          findsOneWidget,
        );
        final bounds = tester.getRect(sheet);
        if (compact) {
          expect(bounds.bottom, closeTo(size.height, 0.1));
          expect(bounds.height, lessThan(size.height));
        } else {
          expect(bounds.left, closeTo(0, 0.1));
          expect(bounds.width, lessThan(size.width));
        }
        final close = find.descendant(
          of: header,
          matching: find.byType(TenturaDismissButton),
        );
        expect(close, findsOneWidget);
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(find.text(description), findsNothing);
        expect(find.text(l10n.beaconDetailsSection), findsOneWidget);
      },
    );
  }
}
