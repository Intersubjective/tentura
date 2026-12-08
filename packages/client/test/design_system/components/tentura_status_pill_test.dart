import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/surface_widget_harness.dart';

void main() {
  testWidgets('positive status has pill corners and a six pixel tone dot', (
    tester,
  ) async {
    const text = 'Готово';
    const tone = TenturaTone.good;
    const key = Key('status pill');
    await pumpSurfaceWidget(
      tester,
      TenturaTheme.light(),
      const KeyedSubtree(
        key: key,
        child: TenturaStatusPill(text, tone: tone),
      ),
    );
    final root = find.byKey(key);
    final label = find.descendant(of: root, matching: find.text(text));
    expect(label, findsOneWidget);
    final toneColor = tenturaToneColor(tester.element(root).tt, tone);
    final dot = find.descendant(
      of: root,
      matching: find.byWidgetPredicate(
        (widget) => switch (widget) {
          DecoratedBox(
            decoration: BoxDecoration(
              :final color,
              :final shape,
              :final borderRadius,
            ),
          ) =>
            color == toneColor &&
                (shape == BoxShape.circle ||
                    borderRadius == BorderRadius.circular(3) ||
                    borderRadius == BorderRadius.circular(TenturaRadii.pill)),
          DecoratedBox(
            decoration: ShapeDecoration(:final color, :final shape),
          ) =>
            color == toneColor && shape is CircleBorder,
          _ => false,
        },
        description: 'round status dot in the positive tone',
      ),
    );
    final dots = [
      for (var index = 0; index < dot.evaluate().length; index++)
        if (tester.getSize(dot.at(index)) == const Size(6, 6)) dot.at(index),
    ];
    expect(dots, hasLength(1));
    final corners = BorderRadius.circular(TenturaRadii.pill);
    final pill = find.ancestor(
      of: label,
      matching: find.descendant(
        of: root,
        matching: find.byWidgetPredicate(
          (widget) => switch (widget) {
            DecoratedBox(decoration: BoxDecoration(:final borderRadius)) =>
              borderRadius == corners,
            DecoratedBox(
              decoration: ShapeDecoration(:final ShapeBorder? shape),
            ) ||
            Material(:final ShapeBorder? shape) =>
              shape is StadiumBorder ||
                  (shape is RoundedRectangleBorder &&
                      shape.borderRadius == corners),
            _ => false,
          },
          description: 'full-radius pill surface',
        ),
      ),
    );
    expect(pill, findsOneWidget);
    expect(tester.getSize(pill).height, greaterThanOrEqualTo(24));
  });
}
