import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

void main() {
  for (final alignment in [Alignment.topLeft, Alignment.topRight]) {
    testWidgets('a wide menu keeps off the screen edges from $alignment', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(375, 667)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: Align(
                alignment: alignment,
                child: TenturaMenuAnchor(
                  menuChildren: const [
                    SizedBox(key: Key('item'), width: 300, height: 48),
                  ],
                  builder: (context, controller, _) => TextButton(
                    onPressed: controller.open,
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final item = tester.getRect(find.byKey(const Key('item')));
      expect(item.left, greaterThanOrEqualTo(8));
      expect(item.right, lessThanOrEqualTo(375 - 8));
    });
  }
}
