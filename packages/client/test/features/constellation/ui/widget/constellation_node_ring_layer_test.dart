import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_trust_badge.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';

import '../../../../support/field_colour_theme.dart';

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    testWidgets('semantic trust badge colours follow the Field palette '
        '(${theme.brightness.name})', (tester) async {
      const fieldInk = Color(0xFFFF9500);
      // The incoming badge may share any of the green Field roles.
      final activeTheme = withFieldColourOverrides(theme, const {
        #trust: fieldInk,
        #viewer: fieldInk,
        #edgeForward: fieldInk,
        #edgeHelp: fieldInk,
        #edgeDraft: fieldInk,
      });
      await _pumpIncomingBadge(tester, activeTheme, TextDirection.ltr);
      _expectIncomingBadge(theme.colorScheme.surface, fieldInk);
    });

    for (final rtl in [false, true]) {
      testWidgets('semantic trust badge colours and directional glyphs '
          '(${theme.brightness.name}, ${rtl ? 'RTL' : 'LTR'})', (tester) async {
        const sentinel = Color(0xFFFF00FF);
        final scheme = theme.colorScheme;
        final tt = theme.extension<TenturaTokens>()!;
        final direction = rtl ? TextDirection.rtl : TextDirection.ltr;
        final outgoing = rtl ? Icons.arrow_back : Icons.arrow_forward;
        final incoming = rtl ? Icons.arrow_forward : Icons.arrow_back;
        final expected = {
          ConstellationTrustBadge.mutual: (scheme.primary, Icons.sync_alt),
          ConstellationTrustBadge.youTrust: (scheme.primary, outgoing),
          ConstellationTrustBadge.contactOnly: (scheme.primary, outgoing),
          ConstellationTrustBadge.theyTrust: (tt.good, incoming),
        };
        final actual = {
          for (final badge in ConstellationTrustBadge.values)
            badge: switch (constellationTrustBadgeStyle(
              badge,
              scheme,
              rtl: rtl,
            )) {
              final style => (style.color, style.icon),
            },
        };
        expect(actual, expected);

        await _pumpIncomingBadge(
          tester,
          theme.copyWith(
            colorScheme: scheme.copyWith(
              tertiary: sentinel,
              secondary: sentinel,
            ),
          ),
          direction,
        );
        _expectIncomingBadge(scheme.surface, tt.good);
      });
    }
  }
}

Future<void> _pumpIncomingBadge(
  WidgetTester tester,
  ThemeData theme,
  TextDirection direction,
) => tester.pumpWidget(
  MaterialApp(
    theme: theme,
    home: Directionality(
      textDirection: direction,
      child: const Center(
        child: ConstellationTrustBadgeSwatch(
          badge: ConstellationTrustBadge.theyTrust,
        ),
      ),
    ),
  ),
);

void _expectIncomingBadge(Color surface, Color ink) {
  final painter = find.descendant(
    of: find.byType(ConstellationTrustBadgeSwatch),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint &&
          widget.painter is ConstellationNodeRingPainter,
    ),
  );
  expect(
    painter,
    paints
      ..circle(color: surface, style: PaintingStyle.fill)
      ..circle(color: ink, style: PaintingStyle.stroke),
  );
}
