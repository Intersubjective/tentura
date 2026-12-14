import 'package:flutter/material.dart';

/// Filled and tonal buttons share a widget type, including their icon variants.
(Color?, Color?) filledButtonEmphasis(
  FilledButton button,
  BuildContext context,
) {
  final defaults = button.defaultStyleOf(context);
  final theme = button.themeStyleOf(context);
  final style = button.style;
  return (
    style?.backgroundColor?.resolve({}) ??
        theme?.backgroundColor?.resolve({}) ??
        defaults.backgroundColor?.resolve({}),
    style?.foregroundColor?.resolve({}) ??
        theme?.foregroundColor?.resolve({}) ??
        defaults.foregroundColor?.resolve({}),
  );
}
