import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Finder inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

/// The painted button colours include any theme and Material defaults.
({Color? background, Color? foreground}) filledButtonColors(
  WidgetTester tester,
  Finder button,
) {
  final material = tester.widget<Material>(
    inside(button, find.byType(Material)),
  );
  return (background: material.color, foreground: material.textStyle?.color);
}

({Color? background, Color? foreground}) attentionButtonColors(
  BuildContext context,
) {
  final style = TenturaButtonStyles.attention(context);
  return (
    background: style.backgroundColor!.resolve({}),
    foreground: style.foregroundColor!.resolve({}),
  );
}
