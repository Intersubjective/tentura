import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: TenturaSupportingPaneScope(
            builder: (context) => TenturaSupportingPaneLayout(
              primarySlivers: const [
                SliverToBoxAdapter(child: Text('primary')),
              ],
              supportingSlivers: const [
                SliverToBoxAdapter(child: Text('supporting')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('supporting pane shares one scroll when the columns fit', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844));
    final scroll = find.byType(CustomScrollView);
    final columns = find.byType(SliverCrossAxisGroup);
    final hairline = find.byType(TenturaVerticalHairline);
    expect(scroll, findsOneWidget);
    expect(columns, findsNothing);
    expect(hairline, findsNothing);

    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    expect(scroll, findsOneWidget);
    expect(find.descendant(of: scroll, matching: columns), findsOneWidget);
    expect(hairline, findsNothing);
  });

  testWidgets(
    'wide: primary and supporting content share a viewport side by side',
    (
      tester,
    ) async {
      await _pump(tester, const Size(1440, 900));

      final primary = find.text('primary');
      final supporting = find.text('supporting');
      final primaryRect = tester.getRect(primary);
      final supportingRect = tester.getRect(supporting);
      expect(supportingRect.left, greaterThan(primaryRect.right));
      expect(supportingRect.width, greaterThanOrEqualTo(320));
      expect(
        primaryRect.width / supportingRect.width,
        inInclusiveRange(1.8, 2.2),
      );
      final primaryViewport = find.ancestor(
        of: primary,
        matching: find.byType(CustomScrollView),
      );
      expect(
        find.descendant(of: primaryViewport, matching: supporting),
        findsOneWidget,
        reason: 'Both columns must move together in the same viewport.',
      );
    },
  );

  testWidgets('narrow: one column, primary first', (tester) async {
    await _pump(tester, const Size(390, 844));

    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(SliverCrossAxisGroup), findsNothing);
    expect(
      tester.getTopLeft(find.text('supporting')).dy,
      greaterThan(tester.getTopLeft(find.text('primary')).dy),
    );
  });
}
