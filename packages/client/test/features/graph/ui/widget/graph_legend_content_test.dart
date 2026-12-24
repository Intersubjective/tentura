import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_trust_badge.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_edge_style.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_colors.dart';
import 'package:tentura/features/graph/ui/util/graph_edge_style.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_content.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_edge_swatch.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_mode.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/field_colour_theme.dart';
import '../../../../support/phone_surface.dart';

Finder _rowFor(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(Row)).first;

Future<L10n> _pumpLegend(
  WidgetTester tester,
  GraphLegendMode mode,
  ThemeData theme,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(child: GraphLegendContent(mode: mode)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return L10n.of(tester.element(find.byType(GraphLegendContent)))!;
}

void _expectGraphEdges(
  WidgetTester tester,
  Map<String, GraphEdgeKind> rows,
  GraphEdgeColors colors,
) {
  expect(find.byType(GraphLegendEdgeSwatch), findsNWidgets(rows.length));
  for (final MapEntry(key: label, value: kind) in rows.entries) {
    final swatch = tester.widget<GraphLegendEdgeSwatch>(
      find.descendant(
        of: _rowFor(label),
        matching: find.byType(GraphLegendEdgeSwatch),
      ),
    );
    final expected = graphEdgeStyle(kind, colors);
    expect(swatch.color ?? swatch.style.color, expected.color, reason: label);
    expect(swatch.style.pattern, expected.pattern, reason: label);
  }
}

Color _helpRingColour(WidgetTester tester, L10n l10n) {
  final helpBorder = tester.widget<DecoratedBox>(
    find.descendant(
      of: _rowFor(l10n.graphLegendHelpOfferer),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border != null,
      ),
    ),
  );
  final border = (helpBorder.decoration as BoxDecoration).border! as Border;
  return border.top.color;
}

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    const sentinel = Color(0xFFFF00FF);
    final scheme = theme.colorScheme;
    final tt = theme.extension<TenturaTokens>()!;
    final overridden = theme.copyWith(
      colorScheme: scheme.copyWith(tertiary: sentinel, secondary: sentinel),
    );

    testWidgets('semantic legend colours follow the Field edge roles '
        '(${theme.brightness.name})', (tester) async {
      const attachment = Color(0xFF995500);
      const grewFrom = Color(0xFF8833CC);
      const help = Color(0xFFC52A2A);
      final custom = withFieldColourOverrides(theme, const {
        #edgeAttachment: attachment,
        #edgeGrewFrom: grewFrom,
        #edgeHelp: help,
      });
      await usePhoneSurface(tester);
      final field = await _pumpLegend(
        tester,
        GraphLegendMode.constellation,
        custom,
      );
      final colours = <String, Color>{};
      for (final label in [
        field.graphLegendConstellationRequestLink,
        field.beaconGrewFromPost,
      ]) {
        final swatch = tester.widget<GraphLegendConstellationEdgeSwatch>(
          find.descendant(
            of: _rowFor(label),
            matching: find.byType(GraphLegendConstellationEdgeSwatch),
          ),
        );
        colours[label] = swatch.style.color;
      }
      final forwards = await _pumpLegend(
        tester,
        GraphLegendMode.forwards,
        custom,
      );
      expect(
        {
          ...colours,
          forwards.graphLegendHelpOfferer: _helpRingColour(tester, forwards),
        },
        {
          field.graphLegendConstellationRequestLink: attachment,
          field.beaconGrewFromPost: grewFrom,
          forwards.graphLegendHelpOfferer: help,
        },
      );
    });

    testWidgets('semantic legend colours match Field edges and trust badges '
        '(${theme.brightness.name})', (tester) async {
      await usePhoneSurface(tester);
      for (final activeTheme in [theme, overridden]) {
        final l10n = await _pumpLegend(
          tester,
          GraphLegendMode.constellation,
          activeTheme,
        );
        final rows = {
          l10n.graphLegendConstellationDirectConnection:
              ConstellationEdgeKind.tier1Path,
          l10n.graphLegendConstellationIndirectConnection:
              ConstellationEdgeKind.tier2Path,
          l10n.graphLegendConstellationRequestLink:
              ConstellationEdgeKind.attachment,
          l10n.graphLegendConstellationWiderNetworkReach:
              ConstellationEdgeKind.ringStub,
          l10n.beaconGrewFromPost: ConstellationEdgeKind.grewFrom,
          l10n.graphLegendConstellationMutualTrust:
              ConstellationEdgeKind.mutualTrust,
        };
        expect(
          find.byType(GraphLegendConstellationEdgeSwatch),
          findsNWidgets(rows.length),
        );
        final actual = <String, ConstellationEdgeStyle>{};
        for (final label in rows.keys) {
          actual[label] = tester
              .widget<GraphLegendConstellationEdgeSwatch>(
                find.descendant(
                  of: _rowFor(label),
                  matching: find.byType(GraphLegendConstellationEdgeSwatch),
                ),
              )
              .style;
        }
        final badgeColors = <ConstellationTrustBadge, int>{};
        for (final badge in ConstellationTrustBadge.values) {
          final row = _rowFor(constellationTrustBadgeLabel(l10n, badge));
          final swatch = find.descendant(
            of: row,
            matching: find.byType(ConstellationTrustBadgeSwatch),
          );
          expect(swatch, findsOneWidget);
          final painter = find.descendant(
            of: swatch,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.painter is ConstellationNodeRingPainter,
            ),
          );
          expect(painter, findsOneWidget);
          final canvas = TestRecordingCanvas();
          tester
              .widget<CustomPaint>(painter)
              .painter!
              .paint(
                canvas,
                tester.getSize(painter),
              );
          final strokes = [
            for (final entry in canvas.invocations)
              if (entry.invocation.memberName == #drawCircle)
                if (entry.invocation.positionalArguments[2]
                    case final Paint paint
                    when paint.style == PaintingStyle.stroke)
                  paint.color,
          ];
          expect(strokes, isNotEmpty, reason: badge.name);
          badgeColors[badge] = strokes.last.toARGB32();
        }
        final expectedBadgeColors = <ConstellationTrustBadge, int>{};
        for (final badge in ConstellationTrustBadge.values) {
          final style = constellationTrustBadgeStyle(badge, scheme, rtl: false);
          // Mutual trust is drawn as a muted rim instead of a glyph disc.
          final color = badge == ConstellationTrustBadge.mutual
              ? constellationMutedRimColor(style.color, scheme.surface)
              : style.color;
          expectedBadgeColors[badge] = color.toARGB32();
        }
        expect(
          {'edges': actual, 'trust badges': badgeColors},
          {
            'edges': {
              for (final MapEntry(key: label, value: kind) in rows.entries)
                label: constellationEdgeStyle(kind, tt, scheme),
            },
            'trust badges': expectedBadgeColors,
          },
        );
      }
    });

    testWidgets('semantic legend colours preserve forwards help and graph '
        'edge samples (${theme.brightness.name})', (tester) async {
      await usePhoneSurface(tester);
      final graphColors = GraphEdgeColors.fromTokens(tt);
      final genealogy = await _pumpLegend(
        tester,
        GraphLegendMode.genealogy,
        overridden,
      );
      _expectGraphEdges(tester, {
        genealogy.graphLegendEdgeGenealogyEgo: GraphEdgeKind.genealogyEgo,
        genealogy.graphLegendEdgeGenealogyTarget: GraphEdgeKind.genealogyTarget,
        genealogy.graphLegendEdgeGenealogyNeutral:
            GraphEdgeKind.genealogyNeutral,
      }, graphColors);

      for (final activeTheme in [theme, overridden]) {
        final forwards = await _pumpLegend(
          tester,
          GraphLegendMode.forwards,
          activeTheme,
        );
        _expectGraphEdges(tester, {
          forwards.graphLegendEdgeEgo: GraphEdgeKind.ego,
          forwards.graphLegendEdgeForwardOther: GraphEdgeKind.other,
        }, graphColors);
        expect(_helpRingColour(tester, forwards), tt.good);
      }
    });
  }
}
