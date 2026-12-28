/// These tests define the public interface of the activity look. Names follow
/// the row and term names of the drawing parameters (Appendix A of
/// docs/plans/activity-edges-plan.md), so each number can be traced to it.
///
/// `ConstellationActivityLook.fromTheme(ThemeData)` picks light or dark by the
/// theme and takes every colour from it, so no caller passes colours in.
///
/// Strengths are fractions from 0 to 1. Widths are half-widths in logical
/// pixels from the centre line; "clear" is where a soft edge reaches zero.
/// `d` is the distance behind the centre of the point, `g` the wake thickness.
///
/// Colour getters:
///  * `pointColor`, `rimColor`: the "Point" and "Rim" rows.
///  * `fibreColor`: the "Fibre" row in light, the "Ink" row in dark.
///  * `glowColor`: the "Glow" row, the activity glow of the Field colours.
///  * `outlineColor`, `flashColor`: "Object outline" and "Sender flash".
///
/// Number getters:
///  * `pointRadius`, `pointStrength`, `pointSoftEdge`.
///  * `rimRadius`, `rimStrength`, `rimSoftEdge`.
///  * `outlineStrength`; `outlineContactHalfWidth`, `outlineFarHalfWidth`,
///    `outlineContactClear`, `outlineFarClear` (at the contact and far from
///    it); `outlineShoulder`, `outlineShoulderStrength` (dark, the latter as a
///    fraction of the peak); `outlineMinSpread`, `outlineMaxSpread` (radians).
///  * `flashStrength`, `flashHalfWidth`, `flashClear`.
///
/// Methods, for values that depend on distance or wake:
///  * `wakeThickness(behindPoint:)`: `g`; negative is ahead of the point.
///  * `fibreStrength(d:, g:)`: fibre with wake; in dark the centre strength.
///  * `fibreHalfWidth(g)`, `fibreClear(g)`.
///  * `glowStrength(g:, onExistingEdge:)`: glow strength in light, the share
///    of the glow in dark. `glowFlat(g)`, `glowClear(g)`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_activity_look.dart';

const _light = TenturaColorPalette.light;
const _dark = TenturaColorPalette.dark;

Matcher _near(double value) => closeTo(value, 0.001);

/// Each 8-bit channel within 1 of [expected].
Matcher _colour(Color expected) => predicate<Color>(
  (actual) => [
    actual.a - expected.a,
    actual.r - expected.r,
    actual.g - expected.g,
    actual.b - expected.b,
  ].every((delta) => delta.abs() <= 1.001 / 255),
  'is within 1 per channel of $expected',
);

void main() {
  final light = ConstellationActivityLook.fromTheme(TenturaTheme.light());
  final dark = ConstellationActivityLook.fromTheme(TenturaTheme.dark());

  group('Activity look colours', () {
    test('light: point, rim and fibre come from the palette', () {
      expect(light.pointColor, _colour(_light.onBrandContainer));
      expect(light.rimColor, _colour(_light.bg));
      final fibre = Color.lerp(_light.brand, _light.onBrandContainer, 0.5)!;
      expect(light.fibreColor, _colour(fibre));
      expect(light.fibreColor, _colour(const Color(0xFF004162)));
    });

    test('dark: rim is the background, point and fibre are the ink', () {
      final ink = Color.lerp(_dark.graphEdgePath, _dark.brand, 0.5)!;
      expect(dark.rimColor, _colour(_dark.bg));
      expect(dark.fibreColor, _colour(ink));
      expect(dark.pointColor, _colour(ink));
    });

    test('outline and sender flash use the fibre colour or ink', () {
      for (final look in [light, dark]) {
        expect(look.outlineColor, look.fibreColor);
        expect(look.flashColor, look.fibreColor);
      }
    });

    test('glow is the activity glow of the Field colours of the theme', () {
      expect(light.glowColor, const Color(0xFF2A9BE0));
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        final field = theme.extension<TenturaFieldColors>()!;
        expect(
          ConstellationActivityLook.fromTheme(theme).glowColor,
          field.activityGlow,
        );
        const replaced = Color(0xFFFF00FF);
        final changed = theme.copyWith(
          extensions: [
            ...theme.extensions.values.where((e) => e is! TenturaFieldColors),
            field.copyWith(activityGlow: replaced),
          ],
        );
        expect(
          ConstellationActivityLook.fromTheme(changed).glowColor,
          replaced,
        );
      }
    });
  });

  group('Activity point and rim', () {
    test('light: sizes, strengths and soft edges', () {
      expect(light.pointRadius, _near(3));
      expect(light.pointStrength, _near(1));
      expect(light.pointSoftEdge, _near(0.7));
      expect(light.rimRadius, _near(4.6));
      expect(light.rimStrength, _near(1));
      expect(light.rimSoftEdge, _near(0.7));
    });

    test('dark: sizes, strengths and soft edges', () {
      expect(dark.pointRadius, _near(3));
      expect(dark.pointStrength, _near(0.9));
      expect(dark.pointSoftEdge, _near(0.8));
      expect(dark.rimRadius, _near(4.6));
      expect(dark.rimStrength, _near(1));
      expect(dark.rimSoftEdge, _near(0.7));
    });
  });

  group('Activity wake thickness', () {
    // Distance behind the point (negative is ahead) -> thickness.
    const table = [
      (6.0, 1.0),
      (0.0, 0.758),
      (-4.0, 0.463),
      (26.0, 0.597),
    ];
    for (final (name, look) in [('light', light), ('dark', dark)]) {
      test('$name: peaks 6 px behind the point and falls off each way', () {
        for (final (behind, g) in table) {
          expect(
            look.wakeThickness(behindPoint: behind),
            _near(g),
            reason: '$behind px behind the point',
          );
        }
      });
    }
  });

  group('Activity fibre strength and width', () {
    test('light: strength by distance behind the point and wake', () {
      for (final (d, g, strength) in const [
        (0.0, 0.0, 0.620),
        (90.0, 0.0, 0.443),
        (180.0, 0.0, 0.378),
        (6.0, 1.0, 0.742),
        (90.0, 0.5, 0.513),
      ]) {
        expect(
          light.fibreStrength(d: d, g: g),
          _near(strength),
          reason: 'd=$d g=$g',
        );
      }
    });

    test('light: half-width and clear distance grow with the wake', () {
      for (final (g, halfWidth, clear) in const [
        (0.0, 0.6, 1.3),
        (0.5, 0.8, 1.5),
        (1.0, 1.0, 1.7),
      ]) {
        expect(light.fibreHalfWidth(g), _near(halfWidth), reason: 'g=$g');
        expect(light.fibreClear(g), _near(clear), reason: 'g=$g');
      }
    });

    test('dark: centre strength by distance behind the point and wake', () {
      for (final (d, g, strength) in const [
        (0.0, 0.0, 0.480),
        (120.0, 0.0, 0.341),
        (240.0, 0.0, 0.290),
        (6.0, 1.0, 0.969),
        (120.0, 0.5, 0.591),
      ]) {
        expect(
          dark.fibreStrength(d: d, g: g),
          _near(strength),
          reason: 'd=$d g=$g',
        );
      }
    });

    test('dark: clear distance grows with the wake', () {
      expect(dark.fibreClear(0), _near(3.2));
      expect(dark.fibreClear(0.5), _near(5.35));
      expect(dark.fibreClear(1), _near(7.5));
    });
  });

  group('Activity glow', () {
    test('light: strength, flat and clear distances grow with the wake', () {
      for (final (g, strength, flat, clear) in const [
        (0.0, 0.06, 1.2, 3.2),
        (0.5, 0.21, 1.9, 5.2),
        (1.0, 0.36, 2.6, 7.2),
      ]) {
        expect(
          light.glowStrength(g: g, onExistingEdge: false),
          _near(strength),
          reason: 'g=$g',
        );
        expect(light.glowFlat(g), _near(flat), reason: 'g=$g');
        expect(light.glowClear(g), _near(clear), reason: 'g=$g');
      }
    });

    test('dark: glow share is lower at rest on an existing edge', () {
      for (final (g, free, onEdge) in const [
        (0.0, 0.06, 0.0),
        (0.5, 0.21, 0.24),
        (1.0, 0.36, 0.48),
      ]) {
        expect(
          dark.glowStrength(g: g, onExistingEdge: false),
          _near(free),
          reason: 'free route, g=$g',
        );
        expect(
          dark.glowStrength(g: g, onExistingEdge: true),
          _near(onEdge),
          reason: 'existing edge, g=$g',
        );
      }
    });
  });

  group('Activity object outline and sender flash', () {
    test('light outline narrows from the contact to the far side', () {
      expect(light.outlineStrength, _near(0.7));
      expect(light.outlineContactHalfWidth, _near(1.2));
      expect(light.outlineFarHalfWidth, _near(0.7));
      expect(light.outlineContactClear, _near(2.1));
      expect(light.outlineFarClear, _near(1.6));
    });

    test('dark outline has a shoulder inside its clear distance', () {
      expect(dark.outlineStrength, _near(0.75));
      expect(dark.outlineShoulder, _near(1.2));
      expect(dark.outlineShoulderStrength, _near(0.28));
      expect(dark.outlineContactClear, _near(4.5));
    });

    test('outline spread is the same in both themes', () {
      for (final look in [light, dark]) {
        expect(look.outlineMinSpread, _near(0.7));
        expect(look.outlineMaxSpread, _near(1.8));
      }
    });

    test('sender flash is stronger in dark', () {
      expect(light.flashStrength, _near(0.3));
      expect(light.flashHalfWidth, _near(0.6));
      expect(light.flashClear, _near(1.5));
      expect(dark.flashStrength, _near(0.5));
    });
  });
}
