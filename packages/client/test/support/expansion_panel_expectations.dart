import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher insetDividerFrame(Color divider) => isA<RoundedRectangleBorder>()
    .having(
      (shape) => shape.borderRadius.resolve(TextDirection.ltr),
      'corners',
      BorderRadius.circular(16),
    )
    .having((shape) => shape.side.color, 'outline color', divider)
    .having((shape) => shape.side.style, 'outline style', BorderStyle.solid);

/// Reads the outer painted frame inside the fold, not the tile configuration
/// or a decoration belonging to the expanded contents.
ShapeBorder paintedExpansionFrame(
  WidgetTester tester,
  Finder fold,
  Finder header,
) {
  expect(fold, findsOneWidget);
  final surfacesWithinFold = find.descendant(
    of: fold,
    matching: find.byWidgetPredicate(
      (widget) => switch (widget) {
        Material(shape: ShapeBorder()) => true,
        DecoratedBox(decoration: ShapeDecoration()) => true,
        _ => false,
      },
      description: 'the surface painting the expansion frame',
    ),
  );
  final surface = find.ancestor(of: header, matching: surfacesWithinFold);
  expect(surface, findsWidgets);
  return switch (tester.widget(surface.first)) {
    Material(shape: final shape?) => shape,
    DecoratedBox(decoration: ShapeDecoration(:final shape)) => shape,
    _ => throw StateError('Expected a shaped surface'),
  };
}
