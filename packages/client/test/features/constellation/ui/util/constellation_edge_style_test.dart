import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_edge_style.dart';

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    test('semantic edge colours and stroke geometry survive legacy scheme '
        'overrides (${theme.brightness.name})', () {
      const sentinel = Color(0xFFFF00FF);
      final scheme = theme.colorScheme;
      final overridden = scheme.copyWith(
        tertiary: sentinel,
        tertiaryContainer: sentinel,
        secondary: sentinel,
      );
      final tt = theme.extension<TenturaTokens>()!;
      final expected =
          <ConstellationEdgeKind, (Color, double, double, double, bool, bool)>{
            ConstellationEdgeKind.tier1Path: (
              tt.graphEdgePath,
              2,
              0,
              0,
              false,
              false,
            ),
            ConstellationEdgeKind.tier2Path: (
              tt.graphEdgePath,
              2,
              6,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.ringStub: (
              tt.graphEdgePath,
              1.5,
              2,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.webForwarded: (
              tt.good,
              1.5,
              2,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.webInside: (tt.good, 1.5, 0, 0, false, false),
            ConstellationEdgeKind.draftRecipient: (
              tt.good,
              1.5,
              6,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.helpBranch: (tt.good, 3, 0, 0, false, false),
            ConstellationEdgeKind.attachment: (
              scheme.primary,
              1.5,
              0,
              0,
              true,
              false,
            ),
            ConstellationEdgeKind.grewFrom: (
              scheme.primary,
              1.5,
              6,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.temporaryPresence: (
              tt.graphEdgePath,
              1,
              4,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.mutualTrust: (
              scheme.primary,
              1.25,
              0,
              0,
              false,
              true,
            ),
            ConstellationEdgeKind.forwardBranch: (
              scheme.onSurfaceVariant,
              1.25,
              4,
              4,
              false,
              false,
            ),
            ConstellationEdgeKind.suggestedTie: (
              tt.graphPhantomAccent,
              1.5,
              1,
              4,
              false,
              false,
            ),
          };
      for (final colors in [scheme, overridden]) {
        final actual = {
          for (final kind in ConstellationEdgeKind.values)
            kind: switch (constellationEdgeStyle(kind, tt, colors)) {
              final style => (
                style.color,
                style.width,
                style.dash,
                style.gap,
                style.endDots,
                style.twin,
              ),
            },
        };
        expect(actual, expected);
      }
    });
  }
}
