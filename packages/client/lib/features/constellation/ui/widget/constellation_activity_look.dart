import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../util/constellation_activity_timeline.dart';

/// Drawing numbers and colours of the Field activity impulses, per theme
/// (Appendix A of docs/plans/activity-edges-plan.md).
///
/// Strengths are fractions from 0 to 1. Widths are half-widths in logical
/// pixels from the centre line; "clear" is where a soft edge reaches zero.
/// `d` is the distance behind the centre of the point, `g` the wake thickness.
/// A null number is one the theme does not draw with.
sealed class ConstellationActivityLook {
  ConstellationActivityLook._(ThemeData theme)
    : rimColor = theme.colorScheme.surface,
      glowColor = theme.extension<TenturaFieldColors>()!.activityGlow;

  factory ConstellationActivityLook.fromTheme(ThemeData theme) =>
      switch (theme.brightness) {
        Brightness.light => _LightActivityLook(theme),
        Brightness.dark => _DarkActivityLook(theme),
      };

  /// How everything but the rim is blended with what is below.
  BlendMode get lightBlendMode;

  final Color rimColor;
  final Color glowColor;

  Color get pointColor;

  /// The fibre in light, the ink in dark.
  Color get fibreColor;
  Color get outlineColor => fibreColor;
  Color get flashColor => fibreColor;

  double get pointRadius => 3;
  double get pointStrength;
  double get pointSoftEdge;

  double get rimRadius => 4.6;
  double get rimStrength => 1;
  double get rimSoftEdge => 0.7;

  double get outlineStrength;
  double? get outlineContactHalfWidth => null;
  double? get outlineFarHalfWidth => null;
  double get outlineContactClear;
  double? get outlineFarClear => null;
  double? get outlineShoulder => null;

  /// Fraction of [outlineStrength].
  double? get outlineShoulderStrength => null;

  /// Fraction of [outlineStrength] for a selected object.
  double get outlineSelectedStrength => 0.6;

  /// Across the outline, [farness] of the way from its contact (0) to where it
  /// ends (1): at `shoulder` its strength is the fraction `shoulderStrength`
  /// of the centre's, at `clear` it is zero.
  ({double shoulder, double shoulderStrength, double clear}) outlineSection(
    double farness,
  );

  /// Radians.
  double get outlineMinSpread => kConstellationActivityOutlineMinSpread;
  double get outlineMaxSpread => kConstellationActivityOutlineMaxSpread;

  double get flashStrength;
  double get flashHalfWidth => 0.6;
  double get flashClear => 1.5;

  /// `g`, centred 6 px behind the point. A negative [behindPoint] is ahead.
  double wakeThickness({required double behindPoint}) {
    final ahead = 6 - behindPoint;
    if (ahead >= 0) return math.exp(-ahead * ahead / 130);
    return 0.7 * math.exp(-ahead * ahead / 800) + 0.3 * math.exp(ahead / 36);
  }

  /// Fibre together with the wake; in dark the strength at the centre.
  double fibreStrength({required double d, required double g});
  double? fibreHalfWidth(double g) => null;
  double fibreClear(double g);

  /// The glow strength in light, the share of the glow in the fibre in dark.
  double glowStrength({required double g, required bool onExistingEdge}) =>
      0.06 + 0.30 * g;
  double? glowFlat(double g) => null;
  double? glowClear(double g) => null;
}

final class _LightActivityLook extends ConstellationActivityLook {
  _LightActivityLook(super.theme)
    : pointColor = theme.colorScheme.onPrimaryContainer,
      fibreColor = Color.lerp(
        theme.colorScheme.primary,
        theme.colorScheme.onPrimaryContainer,
        0.5,
      )!,
      super._();

  @override
  BlendMode get lightBlendMode => BlendMode.srcOver;

  @override
  final Color pointColor;
  @override
  final Color fibreColor;

  @override
  double get pointStrength => 1;
  @override
  double get pointSoftEdge => 0.7;

  @override
  double get outlineStrength => 0.7;
  @override
  double get outlineContactHalfWidth => 1.2;
  @override
  double get outlineFarHalfWidth => 0.7;
  @override
  double get outlineContactClear => 2.1;
  @override
  double get outlineFarClear => 1.6;

  @override
  ({double shoulder, double shoulderStrength, double clear}) outlineSection(
    double farness,
  ) => (
    shoulder: lerpDouble(
      outlineContactHalfWidth,
      outlineFarHalfWidth,
      farness,
    )!,
    shoulderStrength: 1,
    clear: lerpDouble(outlineContactClear, outlineFarClear, farness)!,
  );

  @override
  double get flashStrength => 0.3;

  @override
  double fibreStrength({required double d, required double g}) =>
      0.34 + 0.28 * math.exp(-d / 90) + 0.14 * g;
  @override
  double fibreHalfWidth(double g) => 0.6 + 0.4 * g;
  @override
  double fibreClear(double g) => 1.3 + 0.4 * g;

  @override
  double glowFlat(double g) => 1.2 + 1.4 * g;
  @override
  double glowClear(double g) => 3.2 + 4 * g;
}

final class _DarkActivityLook extends ConstellationActivityLook {
  _DarkActivityLook(super.theme) : super._();

  @override
  BlendMode get lightBlendMode => BlendMode.plus;

  /// The dark ink is the dark activity glow.
  @override
  Color get fibreColor => glowColor;
  @override
  Color get pointColor => fibreColor;

  @override
  double get pointStrength => 0.9;
  @override
  double get pointSoftEdge => 0.8;

  @override
  double get outlineStrength => 0.75;
  @override
  double get outlineContactClear => 4.5;
  @override
  double get outlineShoulder => 1.2;
  @override
  double get outlineShoulderStrength => 0.28;

  @override
  ({double shoulder, double shoulderStrength, double clear}) outlineSection(
    double farness,
  ) => (
    shoulder: outlineShoulder,
    shoulderStrength: outlineShoulderStrength,
    clear: outlineContactClear,
  );

  @override
  double get flashStrength => 0.5;

  @override
  double fibreStrength({required double d, required double g}) =>
      0.26 + 0.22 * math.exp(-d / 120) + 0.5 * g;
  @override
  double fibreClear(double g) => 3.2 + 4.3 * g;

  @override
  double glowStrength({required double g, required bool onExistingEdge}) =>
      onExistingEdge
      ? 0.48 * g
      : super.glowStrength(g: g, onExistingEdge: onExistingEdge);
}
