import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_system_line.dart';

Widget _frame(Widget child) => MaterialApp(
  theme: TenturaTheme.light(),
  home: TenturaResponsiveScope(
    child: Scaffold(
      body: SizedBox(width: double.infinity, child: child),
    ),
  ),
);

void main() {
  group('standalone room system line', () {
    testWidgets('centers one leading icon and one label on the same row', (
      tester,
    ) async {
      const line = RoomSystemLine(
        text: 'Ann joined',
        icon: Icons.person_add_alt_1_outlined,
      );
      await tester.pumpWidget(_frame(line));

      final icon = find.byIcon(Icons.person_add_alt_1_outlined);
      final label = find.text('Ann joined');
      expect(find.byType(Icon), findsOneWidget);
      expect(icon, findsOneWidget);
      expect(label, findsOneWidget);
      expect(tester.widget<Text>(label).textAlign, TextAlign.center);
      final iconRect = tester.getRect(icon);
      final textRect = tester.getRect(label);
      expect(iconRect.right, lessThanOrEqualTo(textRect.left));
      expect(iconRect.center.dy, closeTo(textRect.center.dy, 1));
      expect(
        iconRect.expandToInclude(textRect).center.dx,
        closeTo(tester.getCenter(find.byType(Scaffold)).dx, 1),
      );
    });

    testWidgets('centers the label when no icon is supplied', (tester) async {
      await tester.pumpWidget(
        _frame(const RoomSystemLine(text: 'Status changed')),
      );

      final label = find.text('Status changed');
      expect(label, findsOneWidget);
      expect(find.byType(Icon), findsNothing);
      expect(tester.widget<Text>(label).textAlign, TextAlign.center);
      expect(
        tester.getCenter(label).dx,
        closeTo(tester.getCenter(find.byType(Scaffold)).dx, 1),
      );
    });
  });
}
