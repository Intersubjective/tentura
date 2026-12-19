import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../../integration_test/support/field_tag_menu.dart';
import '../../../support/constellation_tag_hull_drag_harness.dart';
import 'constellation_arrange_harness.dart';
import 'field_tag_hull.dart';
import 'selection_categories.dart';

Map<String, dynamic> tagMoveRequest({
  required String id,
  required String authorId,
  required DateTime now,
}) => {
  '__typename': 'v2_ConstellationRequest',
  'id': id,
  'authorId': authorId,
  'title': 'Лестница',
  'status': 0,
  'needs': <String>[],
  'lastActivityAt': now.toIso8601String(),
  'hasCoordinates': false,
  'isMine': true,
  'viewerHasActiveHelpOffer': false,
  'viewerIsRoomParticipant': false,
  'viewerHasForwardEdge': false,
  'helpOfferCount': 0,
  'coverSource': 0,
  'has_unread': false,
};

/// Select the tag members and two outsiders, remove Requests, and verify
/// the first group drag and a full undo/redo cycle on the real wire path.
Future<void> withReplayedTagMove(
  WidgetTester tester,
  Future<void> Function(
    HullDragHarness h,
    Future<void> Function(String) move,
    List<Map<String, dynamic>> Function(int) batch,
    VoidCallback checkDropped,
  )
  afterRedo,
) async {
  const person = ConstellationAnchorTarget.person;
  final members = [person('ann'), person('bob'), person('cid')];
  final request = ConstellationAnchorTarget.beacon('request');
  final row = tagMoveRequest(
    id: request.id,
    authorId: 'ego',
    now: DateTime.now().toUtc(),
  );
  int? lastRevision;
  await withHullDragField(
    tester,
    (h) async {
      final cubit = h.cubit;
      final selection = h.selection;
      const title = 'Тег tag-a';
      await openHullMenu(
        tester,
        tester.getCenter(fieldHullLabel(title)),
        title,
      );
      final all = find.text('Select visible members');
      await tester.ensureVisible(all);
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(selection.state.targets, unorderedEquals(members.take(2)));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        for (final id in ['cid', request.id]) {
          await tester.tap(hullNode(id), kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
        }
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      expect(selection.state.targets, unorderedEquals([...members, request]));
      await tapCategory(tester, 'Requests');
      expect(selection.state.targets, unorderedEquals(members));
      await tester.tap(find.byKey(const Key('constellation.camera.arrange')));
      await tester.pumpAndSettle();
      expect(selection.state.arranging, isTrue);
      expect(cubit.canUndoArrangement, isFalse);
      final initialDepth = h.placement.history.length;
      expect(cubit.isAnchored(members.last), isFalse);

      Map<String, Offset> positions() => {
        for (final key in [
          'fp:ego',
          for (final id in hullDragPeople) 'fp:$id',
          'fr:request',
          for (final id in hullDragPeople) 'fr:post-$id',
        ])
          if (cubit.graphController.renderSnapshot.resolvePosition(key)
              case final p?)
            key: Offset(p.x, p.y),
      };
      void checkPositions(Map<String, Offset> expected) {
        final actual = positions();
        expect(actual.keys, unorderedEquals(expected.keys));
        for (final e in expected.entries) {
          expect(
            actual[e.key],
            within(distance: 0.5, from: e.value),
            reason: e.key,
          );
        }
      }

      Future<void> move(String id) async {
        final start = tester.getCenter(hullNode(id));
        final drag = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        for (var i = 0; i < 6; i++) {
          await drag.moveBy(const Offset(15, 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await drag.up();
        await flushHullDragWrites(tester);
        await tester.pumpAndSettle();
      }

      List<Map<String, dynamic>> batch(int count) {
        final writes = h.sent.where(
          (r) => r.operationName == 'ConstellationAnchorsApply',
        );
        expect(writes, hasLength(count));
        return (writes.last.variables['ops'] as List)
            .cast<Map<String, dynamic>>();
      }

      final before = positions();
      expect(
        before.keys,
        containsAll([
          'fp:ann',
          'fp:bob',
          'fp:cid',
          'fp:dan',
          'fp:eve',
          'fr:request',
        ]),
      );
      await move('ann');
      final dropped = positions();
      final delta = dropped['fp:ann']! - before['fp:ann']!;
      expect(delta.distance, greaterThan(10));
      checkPositions({
        ...before,
        for (final m in members) 'fp:${m.id}': before['fp:${m.id}']! + delta,
      });
      final ops = batch(1);
      expect(
        ops.map((op) => op['targetId']),
        unorderedEquals(members.map((m) => m.id)),
      );
      expect(ops.map((op) => op['kind']), everyElement('UPSERT'));
      expect(ops.map((op) => op['targetKind']), everyElement('PERSON'));
      expect(selection.state.targets, unorderedEquals(members));
      expect(selection.state.arranging, isTrue);
      expect(cubit.isAnchored(members.last), isTrue);
      expect(h.placement.history.length, initialDepth + 1);
      expect(cubit.canUndoArrangement, isTrue);
      expect(await cubit.undoArrangement(), isTrue);
      await flushHullDragWrites(tester);
      await tester.pumpAndSettle();
      expect(cubit.canUndoArrangement, isFalse);
      expect(
        batch(2).map((op) => op['targetId']),
        unorderedEquals(members.map((m) => m.id)),
      );
      checkPositions(before);
      expect(cubit.isAnchored(members.last), isFalse);
      expect(await cubit.redoArrangement(), isTrue);
      await flushHullDragWrites(tester);
      await tester.pumpAndSettle();
      expect(
        batch(3).map((op) => op['targetId']),
        unorderedEquals(members.map((m) => m.id)),
      );
      checkPositions(dropped);
      expect(cubit.isAnchored(members.last), isTrue);
      expect(selection.state.targets, unorderedEquals(members));
      await afterRedo(h, move, batch, () => checkPositions(dropped));
    },
    arranging: false,
    keepWireOpen: true,
    locale: const Locale('en'),
    surface: const Size(1280, 800),
    tagMembers: const {
      'tag-a': ['ann', 'bob'],
    },
    extraFieldData: {
      'requests': [row],
    },
    anchorResponse: (sent, server) {
      final before = lastRevision ?? server.revision;
      var revision = before;
      final results = <Map<String, dynamic>>[];
      for (final op
          in (sent.variables['ops'] as List).cast<Map<String, dynamic>>()) {
        final id = op['targetId'] as String;
        final position = op['position'] as Map<String, dynamic>?;
        if (position == null) {
          server.anchors.remove(person(id));
        } else {
          server.anchors[person(id)] = arrangePosition(
            (position['xUnits'] as num).toDouble(),
            (position['yUnits'] as num).toDouble(),
          );
        }
        revision++;
        results.add({
          '__typename': 'v2_ConstellationAnchorOpResult',
          'clientOpId': op['clientOpId'],
          'status': 'OK',
          'reason': null,
          'replayed': false,
          'resultingTargetRevision': '$revision',
          'anchor': position == null
              ? null
              : {
                  '__typename': 'v2_ConstellationAnchor',
                  'targetKind': op['targetKind'],
                  'targetId': id,
                  ...position,
                  'revision': '$revision',
                  'placedAt': '2026-11-07T12:00:00.000Z',
                },
        });
      }
      lastRevision = revision;
      return {
        '__typename': 'mutation_root',
        'constellationAnchorsApply': {
          '__typename': 'v2_ConstellationAnchorsApplyResult',
          'beforeRevision': '$before',
          'afterRevision': '$revision',
          'results': results,
        },
      };
    },
  );
}
