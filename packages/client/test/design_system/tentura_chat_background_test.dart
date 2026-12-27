import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

double _distance(Color a, Color b) => math.sqrt(
  math.pow(a.r - b.r, 2) + math.pow(a.g - b.g, 2) + math.pow(a.b - b.b, 2),
);

void main() {
  for (final palette in [TenturaColorPalette.light, TenturaColorPalette.dark]) {
    for (final tint in TenturaChatTint.values) {
      final name = '${palette.brightness.name} ${tint.name}';
      final colors = palette.chatTints[tint]!;

      test('text drawn straight on the $name chat stays readable', () {
        for (final (role, ink) in [
          ('text', palette.text),
          ('textMuted', palette.textMuted),
          ('textFaint', palette.textFaint),
          ('brand', palette.brand),
          ('danger', palette.danger),
        ]) {
          expect(
            _contrast(ink, colors.base),
            greaterThanOrEqualTo(4.5),
            reason: role,
          );
        }
        // Where a stroke of the pattern runs under a letter.
        for (final (role, ink) in [
          ('text', palette.text),
          ('textMuted', palette.textMuted),
        ]) {
          expect(
            _contrast(ink, colors.pattern),
            greaterThanOrEqualTo(4.5),
            reason: '$role on the pattern',
          );
        }
      });

      test('the $name chat stands apart from the page and the bubbles', () {
        for (final (role, surface) in [
          ('page', palette.bg),
          ('incoming bubble', palette.card),
          ('outgoing bubble', palette.brandContainer),
        ]) {
          expect(
            _distance(colors.base, surface),
            greaterThan(0.045),
            reason: role,
          );
        }
        // Visible, but quieter than any text.
        expect(
          _contrast(colors.pattern, colors.base),
          inInclusiveRange(1.08, 1.25),
        );
      });
    }
  }

  Future<RenderObject> pump(
    WidgetTester tester, {
    TenturaChatBackgroundStyle? chosen,
    ThemeData? theme,
  }) async {
    const background = TenturaChatBackground(child: SizedBox.expand());
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? TenturaTheme.light(),
        home: chosen == null
            ? background
            : TenturaChatBackgroundScope(style: chosen, child: background),
      ),
    );
    return tester.renderObject(
      find.descendant(
        of: find.byType(TenturaChatBackground),
        matching: find.byType(CustomPaint),
      ),
    );
  }

  testWidgets('without a choice the chat is neutral with drawings', (
    tester,
  ) async {
    final painted = await pump(tester);
    expect(
      painted,
      paints
        ..rect(
          color: TenturaColorPalette
              .light
              .chatTints[TenturaChatTint.neutral]!
              .base,
        )
        ..rect(),
    );
  });

  testWidgets('the chosen colour follows the theme, and no pattern is drawn', (
    tester,
  ) async {
    final painted = await pump(
      tester,
      chosen: (tint: TenturaChatTint.sand, pattern: TenturaChatPattern.none),
      theme: TenturaTheme.dark(),
    );
    expect(
      painted,
      paints..rect(
        color: TenturaColorPalette.dark.chatTints[TenturaChatTint.sand]!.base,
      ),
    );
    expect(painted, paintsExactlyCountTimes(#drawRect, 1));
  });

  for (final pattern in TenturaChatPattern.values) {
    testWidgets('${pattern.name} paints on every pixel density', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      for (final ratio in [1.0, 1.25, 3.0]) {
        tester.view.devicePixelRatio = ratio;
        final painted = await pump(
          tester,
          chosen: (tint: TenturaChatTint.neutral, pattern: pattern),
        );
        expect(
          painted,
          paintsExactlyCountTimes(
            #drawRect,
            pattern == TenturaChatPattern.none ? 1 : 2,
          ),
        );
      }
    });
  }
}
