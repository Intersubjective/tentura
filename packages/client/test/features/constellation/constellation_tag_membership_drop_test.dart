@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../integration_test/support/field_tag_menu.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import 'fixtures/field_tag_hull.dart';

void main() {
  for (final chip in [false, true]) {
    testWidgets(
      'dropping on a ${chip ? 'chip' : 'hull'} adds one member, restores their position and updates the label menu',
      (tester) async {
        await withTagMenuField(tester, (h) async {
          final graph = h.cubit.graphController;
          final before = graph.getPositionOrNullForId('fp:eve')!;
          final start = tester.getCenter(hullNode('eve'));
          final to = chip
              ? tester.getCenter(fieldTagChip(hullTagName))
              : hullInterior(tester, h);
          final drag = await tester.startGesture(
            start,
            kind: PointerDeviceKind.mouse,
          );
          for (var i = 1; i <= 16; i++) {
            await drag.moveTo(Offset.lerp(start, to, i / 16)!);
            await tester.pump(const Duration(milliseconds: 16));
          }
          await drag.up();
          await flushHullDragWrites(tester);
          expect(h.membershipBatches, [
            [
              {'tagId': 'tag-a', 'personId': 'eve', 'op': 'add', 'source': 0},
            ],
          ]);
          expect(h.server.applies, isEmpty);
          expect(graph.getPositionOrNullForId('fp:eve'), before);
          final label = fieldHullLabel(hullTagName);
          expect(label, findsOneWidget);
          await openHullMenu(tester, tester.getCenter(label), hullTagName);
          expect(
            find.descendant(of: tagMenuFaces, matching: find.text('+1')),
            findsOneWidget,
          );
        });
      },
    );
  }
}
