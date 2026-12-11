import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/widget/graph_node_widget.dart';
import 'package:tentura/main.dart' as app;

import '../test/support/avatar_ring_matchers.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'selecting a person shows its inset ring; expand, back, and reset stay on the graph',
    (tester) async {
      await launchApp(app.main);
      await pumpBounded(tester);

      final runId = uniqueRunId('graph-nav');
      final fixture = await bootstrapFixture(runId: runId);

      await loginAs(tester, fixture.authorEmail);
      await userSubscribe(fixture.helperUserId);

      await openConnectionsGraph(tester, fixture.authorUserId);
      final graphUrl = currentAppUrl();

      // Hop 1: expand the ego neighbourhood (overview paging via cubit).
      await expandEgoNeighbourhood(tester);
      expect(readGraphCubit(tester).canPopFocus, isFalse);

      // Hop 2: focus helper and expand their neighbourhood.
      final helperNodeId = await selectGraphNeighbor(tester);
      final selectedNode = find.byWidgetPredicate(
        (widget) =>
            widget is GraphNodeWidget &&
            widget.nodeDetails.id == helperNodeId &&
            widget.nodeDetails is UserNode,
        description: 'the selected person node',
      );
      expect(selectedNode, findsOneWidget);
      expect(
        selectedNode,
        paintsCircularAvatarRing(
          tester.getSize(selectedNode),
          color: tester.element(selectedNode).fieldColors.selectionRing,
          stroke: 3,
          inset: 4,
        ),
      );
      expect(avatarRingsIn(selectedNode), findsOneWidget);
      await expandFocusedGraphNode(tester);
      final cubit = readGraphCubit(tester);
      expect(cubit.state.focus, helperNodeId);
      expect(cubit.canPopFocus, isTrue);
      expect(cubit.focusPath.length, 2);

      await tapGraphBack(tester);
      expect(readGraphCubit(tester).state.focus, isEmpty);
      expect(readGraphCubit(tester).canPopFocus, isFalse);
      expect(currentAppUrl(), graphUrl);

      await selectGraphNeighbor(tester);
      await expandFocusedGraphNode(tester);
      expect(readGraphCubit(tester).canPopFocus, isTrue);

      final beforeHome = readGraphCubit(tester);
      expect(beforeHome.state.focus, isNotEmpty);
      expect(beforeHome.focusPath.length, greaterThan(1));

      await tapGraphResetToEgo(tester);
      final afterHome = readGraphCubit(tester);
      expect(afterHome.state.focus, isEmpty);
      expect(afterHome.focusPath.length, 1);
      expect(afterHome.canPopFocus, isFalse);
      expect(currentAppUrl(), graphUrl);
    },
  );
}
