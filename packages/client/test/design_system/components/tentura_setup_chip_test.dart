import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../../support/count_badge_expectations.dart';
import '../support/surface_widget_harness.dart';

void main() {
  testWidgets('the setup chip shows the outstanding count and opens on tap', (
    tester,
  ) async {
    const rootKey = Key('setup chip');
    var opened = 0;
    final semantics = tester.ensureSemantics();
    try {
      await pumpSurfaceWidget(
        tester,
        TenturaTheme.light(),
        KeyedSubtree(
          key: rootKey,
          child: TenturaSetupChip(count: 3, onTap: () => opened++),
        ),
      );
      final root = find.byKey(rootKey);
      final tt = tester.element(root).tt;
      final bell = find.descendant(
        of: root,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon &&
              const [
                Icons.notifications,
                Icons.notifications_active,
                Icons.notifications_active_outlined,
                Icons.notifications_none,
                Icons.notifications_outlined,
              ].contains(widget.icon),
          description: 'notification bell',
        ),
      );
      expect(bell, findsOneWidget);
      expectCountBadge(
        tester,
        badge: find.descendant(
          of: root,
          matching: find.byType(TenturaCountBadge),
        ),
        count: '3',
        background: tt.neutralCounter,
        foreground: tt.onNeutralCounter,
      );

      final insetSurfaces = find.descendant(
        of: root,
        matching: find.byWidgetPredicate(
          (widget) => switch (widget) {
            Material(:final Color? color) ||
            ColoredBox(:final Color? color) ||
            DecoratedBox(
              decoration: BoxDecoration(:final Color? color),
            ) => color == tt.inset,
            _ => false,
          },
          description: 'inset chip surface',
        ),
      );
      final surface = find.ancestor(of: bell, matching: insetSurfaces);
      expect(surface, findsOneWidget);
      expect(tester.getSize(surface).height, greaterThanOrEqualTo(28));
      expect(
        tester
            .getSemantics(root)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tester.tap(surface);
      await tester.pump();
      expect(opened, 1);
    } finally {
      semantics.dispose();
    }
  });
}
