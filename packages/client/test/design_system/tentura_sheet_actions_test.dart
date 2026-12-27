import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

void main() {
  Future<void> pump(WidgetTester tester, Size screen, double width) async {
    tester.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: TenturaSheetActions(
                  cancelLabel: 'Cancel',
                  onCancel: () {},
                  primaryLabel: 'Save',
                  onPrimary: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double primaryWidth(WidgetTester tester) =>
      tester.getSize(find.byType(FilledButton)).width;

  testWidgets('a phone stretches the main button', (tester) async {
    await pump(tester, const Size(375, 667), 343);
    expect(primaryWidth(tester), greaterThan(343 / 2));
  });

  testWidgets('a narrow side pane stretches it too', (tester) async {
    await pump(tester, const Size(1440, 900), 343);
    expect(primaryWidth(tester), greaterThan(343 / 2));
  });

  testWidgets('a wide dialog keeps both buttons small at the end', (
    tester,
  ) async {
    await pump(tester, const Size(1440, 900), 528);
    expect(primaryWidth(tester), lessThan(528 / 3));
    expect(
      tester.getRect(find.byType(FilledButton)).right,
      closeTo(528, 1),
    );
    expect(
      tester.getRect(find.byType(FilledButton)).left -
          tester.getRect(find.byType(TextButton)).right,
      lessThan(24),
    );
  });
}
