import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/placement_overlay.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';

typedef _Coordinates = ({
  double xUnits,
  double yUnits,
  int coordinateSpaceVersion,
});

_Coordinates _coordinates(ConstellationAnchorPosition position) => (
  xUnits: position.xUnits,
  yUnits: position.yUnits,
  coordinateSpaceVersion: position.coordinateSpaceVersion,
);

void main() {
  testWidgets(
    'Undo restores the newer drag first after discarding a rejected group member',
    (tester) async {
      final older = arrangePersonOne;
      final rejected = arrangePersonTwo;
      final newer = arrangePersonThree;
      final server = LayoutHistoryServer()
        ..anchors[newer] = arrangePosition(2, -3)
        ..unavailableTargets.add(rejected);
      Map<ConstellationAnchorTarget, _Coordinates> persisted() => {
        for (final entry in server.anchors.entries)
          entry.key: _coordinates(entry.value),
      };
      final original = persisted();
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      final cubit = h.cubit;
      final selection = constellationSelectionForFieldBodyTests()
        ..enterArranging();
      addTearDown(selection.close);
      await pumpArrangeBody(
        tester,
        cubit,
        arrangeV2Enabled: true,
        selection: selection,
        surface: kPhoneSurface,
        locale: const Locale('ru'),
      );
      await tester.pumpAndSettle();

      Map<ConstellationAnchorTarget, _Coordinates> confirmed() => {
        for (final anchor
            in h.fixture.store.current.field!.resolvedAnchorProjection.anchors)
          anchor.target: _coordinates(anchor.position),
      };

      Future<void> settle() async {
        // The outbox starts in widget time; the HTTP harness also needs a
        // real async turn. Keep pumping until the acknowledgement is applied.
        await tester.runAsync(() async {
          var settled = false;
          final result = h.placement.flushPendingPlacements().whenComplete(
            () => settled = true,
          );
          for (var i = 0; i < 100 && !settled; i++) {
            await tester.pump();
            await Future<void>.delayed(Duration.zero);
          }
          expect(settled, isTrue, reason: 'the Field write must settle');
          await result;
        });
        await tester.pumpAndSettle();
      }

      Future<void> drag(
        ConstellationAnchorTarget target, {
        List<ConstellationAnchorTarget> group = const [],
      }) async {
        final nodeId = 'fp:${target.id}';
        final start = cubit.graphController.getPositionOrNullForId(nodeId)!;
        final end = start + const Offset(36, 22);
        cubit
          ..beginDragExisting(target: target, group: group)
          ..updateDragPresentation(nodeId: nodeId, sceneCentre: end);
        await cubit.onExistingNodeDrop(target: target, sceneCentre: end);
        await settle();
      }

      await drag(older, group: [rejected]);
      expect(
        server.batches.single.map((op) => op['targetId']),
        unorderedEquals([older.id, rejected.id]),
      );
      expect(cubit.placementCues.cues, {rejected: PlacementCue.notSaved});
      final afterGroup = confirmed();
      final olderMoved = afterGroup[older];
      expect(olderMoved, isNotNull);
      expect(olderMoved, isNot(original[older]));
      expect(afterGroup[rejected], original[rejected]);

      await drag(newer);
      expect(server.batches, hasLength(2));
      expect(server.batches.last.single['targetId'], newer.id);
      final afterNewer = confirmed();
      expect(afterNewer[newer], isNotNull);
      expect(afterNewer[newer], isNot(original[newer]));
      expect(afterNewer[older], olderMoved);
      expect(cubit.placementCues.cues, {rejected: PlacementCue.notSaved});
      cubit.discardPlacement(rejected);
      await tester.pumpAndSettle();
      expect(cubit.placementCues.cues, isEmpty);
      expect(server.batches, hasLength(2));
      expect(confirmed(), afterNewer);

      final undo = find.byKey(const Key('constellation.arranging.undo'));
      Future<void> undoOnce() async {
        expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
        await tester.ensureVisible(undo);
        await tester.tap(undo);
        await settle();
      }

      await undoOnce();
      final afterFirstUndo = confirmed();
      expect(
        afterFirstUndo[older],
        olderMoved,
        reason: 'the first Undo must leave the older target moved',
      );
      expect(afterFirstUndo[newer], original[newer]);
      expect(afterFirstUndo[rejected], original[rejected]);
      expect(persisted(), afterGroup);

      await undoOnce();
      final afterSecondUndo = confirmed();
      expect(
        afterSecondUndo[older],
        original[older],
        reason: 'the second Undo must restore the older target',
      );
      expect(afterSecondUndo, original);
      expect(persisted(), original);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
