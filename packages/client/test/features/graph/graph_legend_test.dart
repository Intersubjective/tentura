import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/graph/domain/entity/graph_mode.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_colors.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/graph/ui/util/graph_edge_style.dart';

import 'scene_layout_test_support.dart';
import 'package:tentura/features/graph/ui/widget/graph_scaffold.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_content.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_edge_swatch.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/domain/constellation_trust_badge.dart';
import 'package:tentura/features/constellation/ui/util/constellation_edge_style.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_presence_halo_layer.dart';
import 'package:tentura/ui/widget/contact_badge_legend.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_mode.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

const _viewer = Profile(
  id: 'Uviewer',
  displayName: 'Viewer',
  score: 3,
  rScore: 3,
);

class _StubGraphCubit extends Cubit<GraphState> implements GraphCubit {
  _StubGraphCubit({
    this.genealogyMode = false,
    this.forwardsGraphBeaconId,
  }) : super(const GraphState(me: _viewer, focus: '', isAnimated: false));

  @override
  final bool genealogyMode;

  @override
  final String? forwardsGraphBeaconId;

  @override
  GraphMode get mode => forwardsGraphBeaconId != null
      ? GraphMode.forwards
      : genealogyMode
      ? GraphMode.genealogy
      : GraphMode.trust;

  @override
  final graphController = testGraphController();

  @override
  void jumpToEgo({bool resetScale = false}) {}

  @override
  void togglePositiveOnly() {
    if (forwardsGraphBeaconId != null || genealogyMode) {
      return;
    }
    emit(state.copyWith(positiveOnly: !state.positiveOnly));
  }

  @override
  bool get canPopFocus => false;

  @override
  void popFocus() {}

  @override
  void resetToEgo() {}

  @override
  void fitCurrentPath() {}

  @override
  List<String> get focusPath => const [];

  @override
  Set<String> get forwardsRootIds => const {};

  @override
  String get originNodeId => _viewer.id;

  @override
  void selectNode(NodeDetails node, {bool ensureStructuralEdges = true}) {}

  @override
  Future<void> expandNode(NodeDetails node) async {}

  @override
  bool canPageMore(String id) => false;

  @override
  bool isCurrentFocus(String id) => false;

  @override
  void handleNodeTap(NodeDetails node) {}

  @override
  bool hasEverFocused(String id) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<_StubGraphCubit> _pumpGraphBody(
  WidgetTester tester, {
  bool genealogyMode = false,
  String? forwardsGraphBeaconId,
  Size size = const Size(900, 600),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final cubit = _StubGraphCubit(
    genealogyMode: genealogyMode,
    forwardsGraphBeaconId: forwardsGraphBeaconId,
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MultiBlocProvider(
        providers: [
          BlocProvider<GraphCubit>.value(value: cubit),
          BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
        ],
        child: GraphScaffold(
          title: const Text('Graph'),
        ),
      ),
    ),
  );
  await tester.pump();
  return cubit;
}

Future<void> _pumpLegendContent(
  WidgetTester tester,
  GraphLegendMode mode, {
  GraphCubit? cubit,
  Locale? locale,
  double textScale = 1,
}) async {
  final graphCubit = cubit ?? _StubGraphCubit();
  addTearDown(graphCubit.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: child!,
      ),
      home: BlocProvider<GraphCubit>.value(
        value: graphCubit,
        child: Scaffold(
          body: SingleChildScrollView(
            child: GraphLegendContent(mode: mode),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _phoneLegendLocale = Locale('ru');

Future<void> _pumpPhoneLegend(
  WidgetTester tester,
  GraphLegendMode mode,
) async {
  await usePhoneSurface(tester);
  await _pumpLegendContent(
    tester,
    mode,
    locale: _phoneLegendLocale,
    textScale: 1.3,
  );
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'the trust graph legend does not tell desktop users to tap',
    (tester) async {
      await _pumpGraphBody(tester, size: const Size(1440, 900));
      final toggle = find.byIcon(Icons.legend_toggle);
      expect(toggle.hitTestable(), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.down(tester.getCenter(toggle));
      await mouse.up();
      await tester.pumpAndSettle();

      final legend = find.byType(GraphLegendContent);
      expect(legend, findsOneWidget);
      final text = tester
          .widgetList<RichText>(
            find.descendant(of: legend, matching: find.byType(RichText)),
          )
          .map((paragraph) => paragraph.text.toPlainText())
          .join('\n');
      expect(text.trim(), isNotEmpty);
      expect(text, isNot(matches(RegExp(r'\btap\b', caseSensitive: false))));
    },
  );

  testWidgets('legend control expands and collapses', (tester) async {
    await _pumpGraphBody(tester);

    // Legend toggle lives only in the top nav (no bottom-left FAB).
    expect(find.byIcon(Icons.legend_toggle), findsOneWidget);
    expect(find.text('Legend'), findsNothing);

    await tester.tap(find.byIcon(Icons.legend_toggle));
    await tester.pumpAndSettle();

    expect(find.text('Legend'), findsOneWidget);
    expect(
      find.text(lookupL10n(const Locale('en')).graphLegendEdgesTitle),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    expect(find.text('Legend'), findsNothing);
    expect(find.byIcon(Icons.legend_toggle), findsOneWidget);
  });

  testWidgets('trust legend negative row toggles positiveOnly', (tester) async {
    final cubit = _StubGraphCubit();
    await _pumpLegendContent(tester, GraphLegendMode.trust, cubit: cubit);

    expect(find.byType(Switch), findsOneWidget);
    expect(cubit.state.positiveOnly, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(cubit.state.positiveOnly, isFalse);
  });

  testWidgets('trust legend shows negative edge row', (tester) async {
    await _pumpLegendContent(tester, GraphLegendMode.trust);

    expect(find.textContaining('Negative connection'), findsOneWidget);
    expect(find.textContaining('more neighbors'), findsOneWidget);
    expect(find.textContaining('help on this forward'), findsNothing);
  });

  testWidgets('trust legend draws edge swatches', (tester) async {
    await _pumpLegendContent(tester, GraphLegendMode.trust);

    final swatches = tester.widgetList<GraphLegendEdgeSwatch>(
      find.byType(GraphLegendEdgeSwatch),
    );

    expect(swatches, isNotEmpty);
  });

  testWidgets('forwards legend keeps help and edges without avatar badges', (
    tester,
  ) async {
    await _pumpPhoneLegend(tester, GraphLegendMode.forwards);

    final l10n = lookupL10n(_phoneLegendLocale);
    expect(find.text(l10n.graphLegendHelpOfferer), findsOneWidget);
    expect(find.text(l10n.graphLegendHiddenNeighbors), findsNothing);
    expect(find.text(l10n.graphLegendEdgeNegative), findsNothing);
    expect(find.text(l10n.graphLegendEdgesTitle), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeEgo), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeForwardOther), findsOneWidget);
    expect(find.byType(GraphLegendEdgeSwatch), findsNWidgets(2));
    expect(find.byType(ContactBadgeLegend), findsNothing);
  });

  testWidgets('constellation tier-1 swatch matches shared edge style', (
    tester,
  ) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final context = tester.element(find.byType(GraphLegendContent));
    final theme = Theme.of(context);
    final tt = theme.extension<TenturaTokens>()!;
    final expected = constellationEdgeStyle(
      ConstellationEdgeKind.tier1Path,
      tt,
      theme.colorScheme,
    ).color;

    final swatch = tester.widget<GraphLegendConstellationEdgeSwatch>(
      find.byType(GraphLegendConstellationEdgeSwatch).first,
    );
    expect(swatch.style.color, expected);
  });

  testWidgets('constellation request link sample ends in dots', (
    tester,
  ) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final styles = tester
        .widgetList<GraphLegendConstellationEdgeSwatch>(
          find.byType(GraphLegendConstellationEdgeSwatch),
        )
        .map((s) => s.style)
        .toList();
    expect(
      styles,
      hasLength(6),
      reason: 'four kinds plus grewFrom (D5) and mutual trust',
    );
    expect(styles.where((s) => s.endDots), hasLength(1));
  });

  testWidgets('constellation legend names the mutual trust edge, a twin '
      'stroke in the mutual ring colour', (tester) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final row = find.byKey(
      const ValueKey('constellation.legend.edge.mutualTrust'),
    );
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('Trust each other')),
      findsOneWidget,
    );
    final swatch = tester.widget<GraphLegendConstellationEdgeSwatch>(
      find.descendant(
        of: row,
        matching: find.byType(GraphLegendConstellationEdgeSwatch),
      ),
    );
    final context = tester.element(find.byType(GraphLegendContent));
    final theme = Theme.of(context);
    expect(
      swatch.style,
      constellationEdgeStyle(
        ConstellationEdgeKind.mutualTrust,
        theme.extension<TenturaTokens>()!,
        theme.colorScheme,
      ),
    );
    expect(swatch.style.twin, isTrue);
    expect(swatch.style.color, theme.colorScheme.primary);
  });

  testWidgets('trust legend samples come from the shared edge styles', (
    tester,
  ) async {
    await _pumpLegendContent(tester, GraphLegendMode.trust);

    final swatches = tester
        .widgetList<GraphLegendEdgeSwatch>(find.byType(GraphLegendEdgeSwatch))
        .toList();
    const colors = GraphEdgeColors(
      negative: Colors.red,
      ego: Colors.orange,
      neutral: Colors.blue,
      target: Colors.green,
    );
    final negative = graphEdgeStyle(GraphEdgeKind.negative, colors);
    expect(
      swatches.where(
        (s) => s.style.crossMark && s.style.pattern == negative.pattern,
      ),
      hasLength(1),
    );
    expect(
      swatches.where((s) => s.arrowAtStart && s.arrowAtEnd),
      hasLength(1),
      reason: 'mutual trust sample',
    );
    expect(
      swatches.where((s) => !s.arrowAtStart && s.arrowAtEnd),
      hasLength(1),
      reason: 'one-way trust sample',
    );
    expect(find.text('Mutual trust'), findsOneWidget);
    expect(find.text('One-way trust'), findsOneWidget);
  });

  testWidgets(
    'genealogy legend keeps branches and counts without avatar badges',
    (
      tester,
    ) async {
      await _pumpPhoneLegend(tester, GraphLegendMode.genealogy);

      final l10n = lookupL10n(_phoneLegendLocale);
      expect(find.text(l10n.graphLegendEdgesTitle), findsOneWidget);
      expect(find.text(l10n.graphLegendEdgeGenealogyEgo), findsOneWidget);
      expect(find.text(l10n.graphLegendEdgeGenealogyTarget), findsOneWidget);
      expect(find.text(l10n.graphLegendEdgeGenealogyNeutral), findsOneWidget);
      expect(find.text(l10n.graphLegendHiddenChildren), findsOneWidget);
      expect(find.text(l10n.graphLegendEdgeNegative), findsNothing);
      expect(find.byType(GraphLegendEdgeSwatch), findsNWidgets(3));
      expect(find.byType(ContactBadgeLegend), findsNothing);
    },
  );

  testWidgets('expanded layout shows navigation and legend controls', (
    tester,
  ) async {
    await _pumpGraphBody(tester);

    expect(find.byTooltip('Show legend'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
  });

  // #643: the field's legend explains its trust rings, one row per state,
  // instead of the avatar contact badges the field does not draw.
  testWidgets('field legend has a trust row per state, hint on tap', (
    tester,
  ) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    expect(find.text('Trust between you'), findsOneWidget);
    expect(find.byType(ContactBadgeLegend), findsNothing);
    for (final badge in ConstellationTrustBadge.values) {
      final row = find.byKey(
        ValueKey('constellation.legend.trust.${badge.name}'),
      );
      expect(row, findsOneWidget, reason: badge.name);
      expect(
        find.descendant(
          of: row,
          matching: find.byType(ConstellationTrustBadgeSwatch),
        ),
        findsOneWidget,
      );
    }
    for (final label in [
      'Mutual trust',
      'You trust them',
      'They trust you',
      'You trust them · Outside your visible Field',
    ]) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.tap(find.text('You trust them · Outside your visible Field'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'You trust this person, but they are outside your visible Field.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  testWidgets('field legend explains the online halo, hint on tap', (
    tester,
  ) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final row = find.byKey(
      const ValueKey('constellation.legend.presence.online'),
    );
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.byType(ConstellationPresenceHaloSwatch),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Online now'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'A soft green pulse means this person is online. '
        'Text view and the person panel also show Online.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  testWidgets('trust graph legend explains edges without avatar badges', (
    tester,
  ) async {
    await _pumpPhoneLegend(tester, GraphLegendMode.trust);

    final l10n = lookupL10n(_phoneLegendLocale);
    expect(find.text(l10n.graphLegendEdgesTitle), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeEgo), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeOther), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeNegative), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeMutual), findsOneWidget);
    expect(find.text(l10n.graphLegendEdgeOneWay), findsOneWidget);
    expect(find.byType(GraphLegendEdgeSwatch), findsNWidgets(5));
    expect(find.text(l10n.constellationTrustLegendTitle), findsNothing);
    expect(find.byType(ContactBadgeLegend), findsNothing);
    expect(
      find.text('Основные дуги — ваша оценка к ним (не значок глаза)'),
      findsNothing,
    );
  });

  // #261: one plain sentence per field-legend row, on tap (touch) as well as
  // hover — never long-press only.
  testWidgets('field legend rows explain themselves on tap', (tester) async {
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final tooltips = tester
        .widgetList<SemanticsFreeTooltip>(find.byType(SemanticsFreeTooltip))
        .where((t) => t.triggerMode == TooltipTriggerMode.tap)
        .map((t) => t.message)
        .toList();
    expect(tooltips, [
      'You and this person have each marked the other as someone you trust.',
      "You marked this person as someone you trust; they haven't marked you.",
      "This person marked you as someone they trust; you haven't marked them.",
      'You trust this person, but they are outside your visible Field.',
      'One of these two people has marked the other as someone they trust.',
      "These two are linked through other people's trust, not by a direct mark.",
      'Joins a request to the person who asked for help.',
      "You and this person see each other through the trust network, but the Field can't show the path between you.",
      'Shown while someone is selected: a double line joins them to each person on the Field they trust both ways.',
      'A soft green pulse means this person is online. '
          'Text view and the person panel also show Online.',
      'Someone who appeared on your Field in the last week and you have not opened yet.',
      "Something new here: a Request or Post you haven't opened, or new messages in it.",
    ]);

    await tester.ensureVisible(find.text('Wider network reach'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wider network reach'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'You and this person see each other through the trust network, but '
        "the Field can't show the path between you.",
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  // #678: legend rows were read two or three times ("Mutual trust Mutual
  // trust", "Open Open Open") because the row label, the visible text and
  // the swatch's own label all reached one node.
  testWidgets('field legend rows are each announced once', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    for (final label in ['Mutual trust', 'You trust them', 'Open']) {
      expect(find.text(label), findsOneWidget, reason: label);
      expect(
        tester.getSemantics(find.text(label)).getSemanticsData().label,
        label,
        reason: label,
      );
    }
    semantics.dispose();
  });

  // #678: the (i) explanation was not reachable without a pointer.
  testWidgets('field legend hints are buttons that show the hint', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.constellation);
    const hint =
        'You and this person have each marked the other as someone you trust.';

    final node = tester.getSemantics(find.text('Mutual trust'));
    final data = node.getSemanticsData();
    expect(data.label, 'Mutual trust');
    expect(data.hint, hint);
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(find.text(hint), findsNothing);

    node.owner!.performAction(node.id, SemanticsAction.tap);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(hint), findsOneWidget);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  // #678 (QA on 7.50.5): the hint rows were buttons for a screen reader but
  // never took keyboard focus (no tabindex on the web), so a keyboard user
  // could not show the explanation.
  testWidgets('field legend hints take keyboard focus and show on Enter', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.constellation);
    const hint =
        'You and this person have each marked the other as someone you trust.';

    Tristate focusState() => tester
        .getSemantics(find.text('Mutual trust'))
        .getSemanticsData()
        .flagsCollection
        .isFocused;

    // Focusable (a tab stop), not focused yet.
    expect(focusState(), Tristate.isFalse);

    for (var i = 0; i < 30 && focusState() != Tristate.isTrue; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusState(), Tristate.isTrue);
    expect(find.text(hint), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(hint), findsOneWidget);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(hint), findsOneWidget);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  // #678 (QA on 7.54.0): on the web Enter/Space on a focused hint row showed
  // nothing, and afterwards no node had the focus: the hint opened as a
  // tooltip, which put a new node into the tree beside the focused row.
  // Shown from the keyboard, the hint must add nothing to the tree, and
  // the row must keep the focus.
  testWidgets('a hint shown from the keyboard adds no node and keeps focus', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.constellation);
    const hint =
        'You and this person have each marked the other as someone you trust.';

    List<SemanticsData> nodesWithHint() {
      final found = <SemanticsData>[];
      bool visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.label.contains(hint) ||
            data.hint.contains(hint) ||
            data.value.contains(hint) ||
            data.tooltip.contains(hint)) {
          found.add(data);
        }
        node.visitChildren(visit);
        return true;
      }

      visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      return found;
    }

    SemanticsData row() =>
        tester.getSemantics(find.text('Mutual trust')).getSemanticsData();

    for (
      var i = 0;
      i < 30 && row().flagsCollection.isFocused != Tristate.isTrue;
      i++
    ) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(row().flagsCollection.isFocused, Tristate.isTrue);
    expect(nodesWithHint(), hasLength(1));

    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(hint), findsOneWidget, reason: '$key shows it');
      // The sentence is still only the row's own hint…
      final withHint = nodesWithHint();
      expect(withHint, hasLength(1), reason: '$key adds no node');
      expect(withHint.single.label, 'Mutual trust');
      // …and the row still has the focus.
      expect(row().flagsCollection.isFocused, Tristate.isTrue);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
    }
    semantics.dispose();
  });

  // #678 (QA on 7.54.0): Tab from one hint row went out to the map nodes
  // beside the panel and skipped "They trust you". The legend's rows come
  // one after another, whatever sits next to the panel.
  testWidgets('Tab walks the legend rows in order', (tester) async {
    final graphCubit = _StubGraphCubit();
    addTearDown(graphCubit.close);
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: BlocProvider<GraphCubit>.value(
          value: graphCubit,
          child: Scaffold(
            body: Stack(
              children: [
                const SizedBox(
                  width: 400,
                  child: SingleChildScrollView(
                    child: GraphLegendContent(
                      mode: GraphLegendMode.constellation,
                    ),
                  ),
                ),
                // A map node beside the panel, level with its rows.
                for (var top = 0.0; top < 900; top += 20)
                  Positioned(
                    left: 600,
                    top: top,
                    child: TextButton(
                      onPressed: () {},
                      child: Text('node $top'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The row whose own focus node has the focus. A scope or any other node
    // around several rows (the page before the first Tab) is no row.
    String? focusedRow() {
      final focus = FocusManager.instance.primaryFocus;
      final context = focus?.context;
      if (focus == null || focus is FocusScopeNode || context == null) {
        return null;
      }
      final inside = [
        for (final label in [
          'Mutual trust',
          'You trust them',
          'They trust you',
          'You trust them · Outside your visible Field',
        ])
          if (find
              .ancestor(
                of: find.text(label),
                matching: find.byWidget(context.widget),
              )
              .evaluate()
              .isNotEmpty)
            label,
      ];
      return inside.length == 1 ? inside.single : null;
    }

    for (var i = 0; i < 100 && focusedRow() != 'Mutual trust'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusedRow(), 'Mutual trust');
    for (final next in [
      'You trust them',
      'They trust you',
      'You trust them · Outside your visible Field',
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusedRow(), next);
    }
  });

  // Guard: rows without a hint stay plain text, not tab stops.
  testWidgets('legend rows without a hint are not focusable', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.constellation);

    final data = tester.getSemantics(find.text('Open')).getSemanticsData();
    expect(data.label, 'Open');
    expect(data.flagsCollection.isFocused, Tristate.none);
    expect(data.flagsCollection.isButton, isFalse);
    semantics.dispose();
  });

  testWidgets('negative edge toggle is one switch with its own label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLegendContent(tester, GraphLegendMode.trust);

    final node = tester.getSemantics(find.text('Negative connection'));
    final data = node.getSemanticsData();
    expect(data.label, 'Show negative connections');
    // Negative connections start hidden (positiveOnly).
    expect(data.flagsCollection.isToggled, Tristate.isFalse);
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    node.owner!.performAction(node.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(find.text('Negative connection'))
          .getSemanticsData()
          .flagsCollection
          .isToggled,
      Tristate.isTrue,
    );
    semantics.dispose();
  });
}
