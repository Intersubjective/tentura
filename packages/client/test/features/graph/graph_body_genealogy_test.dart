import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/graph/domain/entity/graph_mode.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';

import 'scene_layout_test_support.dart';
import 'package:tentura/features/graph/ui/widget/graph_scaffold.dart';
import 'package:tentura/features/graph/ui/widget/graph_node_widget.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/avatar_rating_paints.dart';

class _ViewerCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ViewerCubit() : super(const ProfileState(profile: _viewer));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _viewer = Profile(
  id: 'Uviewer',
  displayName: 'Viewer',
  score: 3,
  rScore: 3,
);

class _StubGraphCubit extends Cubit<GraphState> implements GraphCubit {
  _StubGraphCubit({required this.genealogyMode, this.forwardsGraphBeaconId})
    : super(const GraphState(me: _viewer, focus: '', isAnimated: false));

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
  Set<String> get forwardsRootIds => const {};

  @override
  bool get canPopFocus => false;

  @override
  String get originNodeId => _viewer.id;

  @override
  List<String> get focusPath => [_viewer.id];

  @override
  void jumpToEgo({bool resetScale = false}) {}

  @override
  void popFocus() {}

  @override
  void resetToEgo() {}

  @override
  void fitCurrentPath() {}

  @override
  void togglePositiveOnly() {}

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
  required bool genealogyMode,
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
          BlocProvider<ProfileCubit>(create: (_) => _ViewerCubit()),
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

void main() {
  testWidgets(
    'expanded genealogy mode hides positive-only filter toggle',
    (tester) async {
      await _pumpGraphBody(tester, genealogyMode: true);

      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
      expect(find.byIcon(Icons.filter_alt_outlined), findsNothing);
      expect(find.byIcon(Icons.filter_alt_off_outlined), findsNothing);
    },
  );

  testWidgets(
    'expanded relationships mode shows positive-only filter toggle',
    (tester) async {
      await _pumpGraphBody(tester, genealogyMode: false);

      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
      expect(find.byIcon(Icons.filter_alt_off_outlined), findsNothing);
    },
  );

  for (final mode in [GraphMode.genealogy, GraphMode.forwards]) {
    testWidgets('${mode.name} graph shows people without avatar rating marks', (
      tester,
    ) async {
      final cubit = await _pumpGraphBody(
        tester,
        genealogyMode: mode == GraphMode.genealogy,
        forwardsGraphBeaconId: mode == GraphMode.forwards ? 'B1' : null,
      );
      const profile = mutuallyTrustedRatedProfile;
      final node = mode == GraphMode.genealogy
          ? const GenealogyUserNode(nodeKey: 'Gpeer', user: profile)
          : const UserNode(user: profile);
      cubit.graphController.reconcileTopology({node}, const {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final nodes = find.byType(GraphNodeWidget);
      expect(
        find.descendant(of: nodes, matching: avatarFor(profile.id)),
        findsOneWidget,
      );
      expect(
        avatarRatingPaints(
          tester,
          find.descendant(of: nodes, matching: find.byType(TenturaAvatar)),
        ),
        isEmpty,
      );
    });
  }

  testWidgets('genealogy reset uses origin copy in app bar', (tester) async {
    await _pumpGraphBody(tester, genealogyMode: true);

    expect(find.byTooltip('Reset to origin'), findsOneWidget);
    expect(find.byTooltip('Reset to me'), findsNothing);
  });
}
