import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'constellation_field_test_harness.dart';
import 'selection_categories.dart';

final account = ConstellationAnchorTarget.person('k1');
const phantom = ConstellationAnchorPhantomTarget('k1');
final request = ConstellationAnchorTarget.beacon('k1');
final post = ConstellationAnchorTarget.beacon('k2');
final mixedTargets = [account, phantom, request, post];

Offset markerPosition(
  WidgetTester tester,
  ConstellationCubit cubit,
  ConstellationAnchorTarget target,
) {
  final controller = cubit.graphController;
  final id = constellationGraphNodeIdForTarget(target);
  final point = controller.renderSnapshot.resolvePosition(id);
  expect(point, isNotNull, reason: 'Expected a rendered $id');
  final origin = tester.getTopLeft(
    find.byKey(const Key('constellation.selection.box_rect')),
  );
  return origin + controller.sceneToViewportLocal(Offset(point!.x, point.y));
}

Future<void> boxMixedField(
  WidgetTester tester,
  ConstellationCubit cubit,
) async {
  final selection = tester.constellationSelectionUnderTest()
    ..setSelecting(true);
  await tester.pumpAndSettle();
  // Leave room for a blank start above and to the left even on the phone.
  cubit.frameField(insets: const EdgeInsets.fromLTRB(82, 162, 82, 158));
  await tester.pumpAndSettle();
  final centers = [
    for (final target in mixedTargets) markerPosition(tester, cubit, target),
  ];
  final bounds = centers
      .map((p) => Rect.fromPoints(p, p))
      .reduce((a, b) => a.expandToInclude(b));
  await drawSelectionBox(tester, bounds.inflate(54));
  await tester.pumpAndSettle();
  expect(selection.state.targets, orderedEquals(mixedTargets));
}
