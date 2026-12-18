import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../../integration_test/support/field_tag_menu.dart';
import '../../../support/constellation_tag_hull_drag_harness.dart';

const _desktop = Size(1280, 800);
const hullTagName = 'Соседи';
Finder hullNode(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));
ConstellationTagHullLayer hullLayer(WidgetTester tester) => tester
    .widget<ConstellationTagHullLayer>(find.byType(ConstellationTagHullLayer));

// Both triangles share the top edge Ann--Bob. Check the actual map geometry
// so a blank-canvas tap cannot satisfy the Arrange and Choose assertions.
Offset hullInterior(
  WidgetTester tester,
  HullDragHarness h, {
  bool overlap = false,
}) {
  final point =
      (tester.getCenter(hullNode('ann')) + tester.getCenter(hullNode('bob'))) /
          2 +
      const Offset(0, 24);
  final scene = h.cubit.graphController.globalToScene(point)!;
  expect(h.cubit.mapNodeAtSceneCentre(scene), isNull);
  for (final tag in ['tag-a', if (overlap) 'tag-b']) {
    final path = buildConstellationTagHullPath([
      for (final id in hullLayer(tester).peopleOf(tag))
        ?h.cubit.graphController.getPositionOrNullForId('fp:$id'),
    ]);
    expect(path.contains(scene), isTrue, reason: 'inside $tag');
  }
  return point;
}

Future<void> openHullMenu(
  WidgetTester tester,
  Offset point,
  String name,
) async {
  await tester.tapAt(point);
  await tester.pumpAndSettle();
  expect(
    tagMenuTitle(name),
    findsOneWidget,
    reason: 'the top hull opens its named menu',
  );
  expect(tagMenuFaces, findsOneWidget);
}

Future<void> withTagMenuField(
  WidgetTester tester,
  Future<void> Function(HullDragHarness) body, {
  bool overlapping = false,
  Map<String, List<String>>? members,
  List<String> unreachable = const [],
}) => withHullDragField(
  tester,
  body,
  arranging: false,
  surface: _desktop,
  locale: const Locale('en'),
  keepWireOpen: true,
  acceptDrops: true,
  overlapping: overlapping,
  tagMembers: members,
  unreachablePeerIds: unreachable,
);
