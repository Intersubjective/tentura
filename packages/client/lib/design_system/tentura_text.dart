import 'package:flutter/material.dart';

import 'tentura_window_class.dart';

/// Named Roboto Flex text styles for the Tentura type scale.
abstract final class TenturaText {
  static const String _kFontFamily = 'Roboto Flex';

  static const FontFeature tabularFigures = FontFeature.tabularFigures();

  static TextStyle withTabular(TextStyle s) =>
      s.copyWith(fontFeatures: const [tabularFigures]);

  static TextStyle _style(
    Color color, {
    required double size,
    required double lineHeight,
    required int weight,
    double letterSpacing = 0,
  }) => TextStyle(
    color: color,
    fontFamily: _kFontFamily,
    fontSize: size,
    height: lineHeight / size,
    fontWeight: FontWeight(weight),
    fontVariations: [
      FontVariation('wght', weight.toDouble()),
      const FontVariation('wdth', 100),
    ],
    letterSpacing: letterSpacing,
  );

  static TextStyle pageTitle(BuildContext context) => displaySmall(
    Theme.of(context).colorScheme.onSurface,
    windowClass: context.windowClass,
  );

  static TextStyle detailTitle(BuildContext context) => headlineSmall(
    Theme.of(context).colorScheme.onSurface,
    windowClass: context.windowClass,
  );

  static TextStyle sectionTitle(Color color) =>
      _style(color, size: 20, lineHeight: 26, weight: 650);

  static TextStyle cardTitle(Color color) =>
      _style(color, size: 18, lineHeight: 24, weight: 600);

  static TextStyle body(Color color) => bodyMedium(color);

  static TextStyle meta(Color color) =>
      _style(color, size: 14, lineHeight: 20, weight: 400);

  static TextStyle command(Color color) => labelLarge(color);

  static TextStyle eyebrow(Color color) =>
      _style(color, size: 12, lineHeight: 16, weight: 650, letterSpacing: 0.5);

  static TextStyle title(Color color) => cardTitle(color);

  static TextStyle bodySmall(Color color) => meta(color);

  /// A floating field label: Material paints it at 3/4 of this size, so this
  /// one reads as [meta].
  static TextStyle floatingLabel(Color color) =>
      _style(color, size: 14 / 0.75, lineHeight: 20 / 0.75, weight: 400);

  /// Dense metadata for HUD multiline rows.
  static TextStyle hudBodySmall(Color color) =>
      meta(color).copyWith(height: 1.25);

  /// Status line on cards. Prefer TenturaStatusText for semantic color.
  static TextStyle status(Color color) => meta(color);

  static TextStyle tabLabel(Color color, {bool selected = true}) => labelLarge(
    color,
    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
  );

  static TextStyle displayLarge(Color color) =>
      _style(color, size: 57, lineHeight: 64, weight: 400);

  static TextStyle displayMedium(Color color) =>
      _style(color, size: 45, lineHeight: 52, weight: 400);

  static TextStyle displaySmall(
    Color color, {
    WindowClass windowClass = WindowClass.compact,
  }) => windowClass == WindowClass.compact
      ? _style(color, size: 36, lineHeight: 40, weight: 700)
      : _style(color, size: 44, lineHeight: 48, weight: 700);

  static TextStyle headlineLarge(Color color) =>
      _style(color, size: 32, lineHeight: 40, weight: 650);

  static TextStyle headlineMedium(Color color) =>
      _style(color, size: 28, lineHeight: 36, weight: 650);

  static TextStyle headlineSmall(
    Color color, {
    WindowClass windowClass = WindowClass.compact,
  }) => windowClass == WindowClass.compact
      ? _style(color, size: 28, lineHeight: 34, weight: 650)
      : _style(color, size: 36, lineHeight: 42, weight: 650);

  static TextStyle titleLarge(Color color) => sectionTitle(color);

  static TextStyle titleSmall(Color color) =>
      _style(color, size: 16, lineHeight: 22, weight: 600);

  static TextStyle bodyLarge(Color color) =>
      _style(color, size: 18, lineHeight: 26, weight: 400);

  static TextStyle bodyMedium(
    Color color, {
    FontWeight fontWeight = FontWeight.w400,
  }) => _style(color, size: 16, lineHeight: 24, weight: fontWeight.value);

  static TextStyle labelLarge(
    Color color, {
    FontWeight fontWeight = FontWeight.w600,
  }) => _style(color, size: 14, lineHeight: 20, weight: fontWeight.value);

  static TextStyle labelMedium(
    Color color, {
    FontWeight fontWeight = FontWeight.w600,
  }) => _style(color, size: 12, lineHeight: 16, weight: fontWeight.value);

  static TextStyle labelSmall(Color color) => eyebrow(color);
}
