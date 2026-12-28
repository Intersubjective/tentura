import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

TenturaFieldColors _fieldExtension(ThemeData theme) {
  final field = theme.extension<TenturaFieldColors>();
  if (field == null) fail('The theme must register TenturaFieldColors');
  return field;
}

TenturaFieldColors _expectFieldRegistration(ThemeData theme) {
  expect(
    theme.extensions.keys.map((type) => type.toString()),
    isNot(contains('TenturaFieldBackdropColors')),
    reason: 'Field colors should have one registered theme extension',
  );
  return _fieldExtension(theme);
}

Map<String, Color> _roleColors(TenturaFieldColors field) => {
  'line': field.line,
  'selectionRing': field.selectionRing,
  'trust': field.trust,
  'viewer': field.viewer,
  'edgeForward': field.edgeForward,
  'edgeHelp': field.edgeHelp,
  'edgeDraft': field.edgeDraft,
  'edgeAttachment': field.edgeAttachment,
  'edgeGrewFrom': field.edgeGrewFrom,
  'labelPlate': field.labelPlate,
  'labelPlateHairline': field.labelPlateHairline,
  'minimapViewport': field.minimapViewport,
  'minimapDot': field.minimapDot,
  'activityGlow': field.activityGlow,
};

/// Keeps palette inputs fixed while replacing only the legacy scheme roles.
class _PaletteWithLegacyOverrides extends TenturaColorPalette {
  _PaletteWithLegacyOverrides(TenturaColorPalette palette)
    : super(
        brightness: palette.brightness,
        brand: palette.brand,
        onBrand: palette.onBrand,
        brandContainer: palette.brandContainer,
        onBrandContainer: palette.onBrandContainer,
        bg: palette.bg,
        card: palette.card,
        inset: palette.inset,
        insetStrong: palette.insetStrong,
        frame: palette.frame,
        navSurface: palette.navSurface,
        chatTints: palette.chatTints,
        navDivider: palette.navDivider,
        paneBorder: palette.paneBorder,
        divider: palette.divider,
        chipInCard: palette.chipInCard,
        chipInCardBorder: palette.chipInCardBorder,
        photoHairline: palette.photoHairline,
        icon: palette.icon,
        outline: palette.outline,
        outlineVariant: palette.outlineVariant,
        addTagOutline: palette.addTagOutline,
        selection: palette.selection,
        onSelection: palette.onSelection,
        attention: palette.attention,
        onAttention: palette.onAttention,
        attentionContainer: palette.attentionContainer,
        onAttentionContainer: palette.onAttentionContainer,
        attentionInset: palette.attentionInset,
        attentionInsetBorder: palette.attentionInsetBorder,
        attentionCounter: palette.attentionCounter,
        onAttentionCounter: palette.onAttentionCounter,
        neutralCounter: palette.neutralCounter,
        onNeutralCounter: palette.onNeutralCounter,
        finishedTile: palette.finishedTile,
        onFinishedTile: palette.onFinishedTile,
        text: palette.text,
        textMuted: palette.textMuted,
        textFaint: palette.textFaint,
        good: palette.good,
        goodContainer: palette.goodContainer,
        onGoodContainer: palette.onGoodContainer,
        warn: palette.warn,
        warnContainer: palette.warnContainer,
        onWarnContainer: palette.onWarnContainer,
        danger: palette.danger,
        onDanger: palette.onDanger,
        dangerContainer: palette.dangerContainer,
        onDangerContainer: palette.onDangerContainer,
        scrim: palette.scrim,
        avatarHues: palette.avatarHues,
        capabilities: palette.capabilities,
      );

  static const sentinel = Color(0xFFFF00FF);

  @override
  ColorScheme toColorScheme() => super.toColorScheme().copyWith(
    tertiary: sentinel,
    tertiaryContainer: sentinel,
    secondary: sentinel,
  );
}

void main() {
  testWidgets(
    'field colors resolve to the active light and dark theme extension',
    (
      tester,
    ) async {
      final probe = Builder(builder: (_) => const SizedBox.shrink());
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: probe,
            themeAnimationDuration: Duration.zero,
          ),
        );

        final context = tester.element(find.byWidget(probe));
        final activeTheme = Theme.of(context);
        final extension = _expectFieldRegistration(activeTheme);
        expect(activeTheme.brightness, theme.brightness);
        expect(context.fieldColors, same(extension));
      }
    },
  );

  group('Field contour colours', () {
    for (final (name, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      test('$name: contour line sits at ~1.1-1.2:1 on the Field surface', () {
        final backdrop = _fieldExtension(theme);
        // The Field paints on the scaffold surface.
        final surface = theme.scaffoldBackgroundColor;
        expect(surface, theme.colorScheme.surface);
        final ratio = _contrast(backdrop.line, surface);
        expect(ratio, inInclusiveRange(1.05, 1.25), reason: 'ratio $ratio');
        expect(backdrop.line.a, 1.0, reason: 'opaque, no raw alpha');
      });

      test('$name: derived from the surface roles, never a tag colour', () {
        final backdrop = _fieldExtension(theme);
        expect(
          backdrop,
          _fieldExtension(
            TenturaTheme.fromPalette(
              name == 'light'
                  ? TenturaColorPalette.light
                  : TenturaColorPalette.dark,
            ),
          ),
        );
        final tags = theme.extension<TenturaTagColors>()!;
        for (final swatch in tags.swatches) {
          expect(backdrop.line, isNot(swatch.accent));
          expect(backdrop.line, isNot(swatch.container));
        }
        // Lines read as a slightly-inked surface: between surface and
        // onSurface in luminance.
        final l = backdrop.line.computeLuminance();
        final s = theme.colorScheme.surface.computeLuminance();
        final o = theme.colorScheme.onSurface.computeLuminance();
        expect(l, inInclusiveRange(math.min(s, o), math.max(s, o)));
      });
    }

    test('light and dark differ, and lerp blends them', () {
      final light = _fieldExtension(TenturaTheme.light());
      final dark = _fieldExtension(TenturaTheme.dark());
      expect(light.line, isNot(dark.line));
      expect(light.lerp(dark, 0), light);
      expect(light.lerp(dark, 1), dark);
      expect(
        light.lerp(dark, 0.5).line,
        Color.lerp(light.line, dark.line, 0.5),
      );
      expect(light.copyWith().line, light.line);
    });

    for (final (theme, palette, ink) in [
      (TenturaTheme.light(), TenturaColorPalette.light, 0.08),
      (TenturaTheme.dark(), TenturaColorPalette.dark, 0.065),
    ]) {
      test('Field colour roles preserve the palette with legacy overrides '
          '(${theme.brightness.name})', () {
        final field = _expectFieldRegistration(theme);
        final overriddenTheme = TenturaTheme.fromPalette(
          _PaletteWithLegacyOverrides(palette),
        );
        final overridden = _expectFieldRegistration(overriddenTheme);
        final scheme = theme.colorScheme;
        final tt = theme.extension<TenturaTokens>()!;
        final expected = {
          'line': Color.lerp(scheme.surface, scheme.onSurface, ink),
          'selectionRing': scheme.primary,
          'trust': scheme.primary,
          'viewer': tt.good,
          'edgeForward': tt.good,
          'edgeHelp': tt.good,
          'edgeDraft': tt.good,
          'edgeAttachment': scheme.primary,
          'edgeGrewFrom': scheme.primary,
          'labelPlate': tt.card,
          'labelPlateHairline': tt.photoHairline,
          'minimapViewport': scheme.primary,
          'minimapDot': scheme.primary,
          'activityGlow': theme.brightness == Brightness.light
              ? const Color(0xFF2A9BE0)
              : Color.lerp(tt.graphEdgePath, palette.brand, 0.5),
        };
        expect(_roleColors(field), expected);
        final sentinelScheme = overriddenTheme.colorScheme;
        const sentinel = _PaletteWithLegacyOverrides.sentinel;
        expect(sentinelScheme.tertiary, sentinel);
        expect(sentinelScheme.tertiaryContainer, sentinel);
        expect(sentinelScheme.secondary, sentinel);
        expect(_roleColors(overridden), expected);
        expect(_roleColors(overridden).values, isNot(contains(sentinel)));
        expect(overridden, field);
        expect(
          _contrast(field.line, scheme.surface),
          inInclusiveRange(1.05, 1.25),
        );
        expect(field.line.a, 1.0);
        expect(field.labelPlate.a, 1.0);
      });
    }
  });

  group('Field activity glow', () {
    final light = _fieldExtension(TenturaTheme.light());
    final dark = _fieldExtension(TenturaTheme.dark());

    test('light theme glow is the accepted sky blue', () {
      expect(light.activityGlow, const Color(0xFF2A9BE0));
      expect(
        TenturaColorPalette.light.activityGlow,
        const Color(0xFF2A9BE0),
      );
    });

    test('dark theme glow is the midpoint of path ink and brand', () {
      const palette = TenturaColorPalette.dark;
      final expected = Color.lerp(palette.graphEdgePath, palette.brand, 0.5)!;
      final glow = dark.activityGlow;
      for (final (channel, actual, wanted) in [
        ('alpha', glow.a, expected.a),
        ('red', glow.r, expected.r),
        ('green', glow.g, expected.g),
        ('blue', glow.b, expected.b),
      ]) {
        expect(actual, closeTo(wanted, 1.001 / 255), reason: channel);
      }
    });

    test('copyWith replaces only the glow and keeps it when omitted', () {
      const replaced = Color(0xFFFF00FF);
      final changed = light.copyWith(activityGlow: replaced);
      expect(changed.activityGlow, replaced);
      expect(_roleColors(changed), {
        ..._roleColors(light),
        'activityGlow': replaced,
      });
      expect(changed.copyWith().activityGlow, replaced);
      expect(
        changed.copyWith(line: light.line).activityGlow,
        replaced,
      );
    });

    test('colours differing only in the glow are not equal', () {
      expect(
        light.copyWith(activityGlow: const Color(0xFFFF00FF)),
        isNot(light),
      );
      expect(light.copyWith(activityGlow: light.activityGlow), light);
    });

    test('lerp blends the glow and keeps both endpoints', () {
      final from = light.activityGlow;
      final to = dark.activityGlow;
      expect(from, isNot(to));
      expect(light.lerp(dark, 0).activityGlow, from);
      expect(light.lerp(dark, 1).activityGlow, to);
      expect(
        light.lerp(dark, 0.5).activityGlow,
        Color.lerp(from, to, 0.5),
      );
    });
  });
}
