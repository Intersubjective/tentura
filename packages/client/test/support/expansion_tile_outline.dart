import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

RoundedRectangleBorder insetExpansionOutline(ThemeData theme) =>
    RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(16)),
      side: BorderSide(color: theme.extension<TenturaTokens>()!.divider),
    );

/// The settled frame around the whole tile, not its input shape properties
/// or a decoration inside the expanded content. Flutter paints shaped
/// Material with the same border it uses for its PhysicalShape clip.
({ShapeBorder shape, Rect bounds}) paintedExpansionOutline(
  WidgetTester tester,
  Finder fold,
) {
  final frame = find
      .descendant(
        of: fold,
        matching: find.byWidgetPredicate(
          (widget) => switch (widget) {
            PhysicalShape(clipper: ShapeBorderClipper()) => true,
            DecoratedBox(decoration: ShapeDecoration()) => true,
            _ => false,
          },
        ),
      )
      .first;
  expect(
    frame,
    findsOneWidget,
    reason: 'the fold should have a rendered frame',
  );
  final shape = switch (tester.widget(frame)) {
    PhysicalShape(clipper: ShapeBorderClipper(:final shape)) => shape,
    DecoratedBox(decoration: ShapeDecoration(:final shape)) => shape,
    _ => throw StateError('Expected an expansion frame'),
  };
  return (shape: shape, bounds: tester.getRect(frame));
}
