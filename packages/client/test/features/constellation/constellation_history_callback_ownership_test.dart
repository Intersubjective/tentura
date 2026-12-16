import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_arrangement_history.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/scene/constellation_arrangement_layout.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';

Future<void> _dragWithMagnet(LayoutHistoryHarness h) async {
  h.placement.place(
    parent: arrangePersonOne,
    position: arrangePosition(7, 2),
    companions: const [],
    tagMagnetsBefore: const {'friends': (x: 100.0, y: 120.0)},
    tagMagnetsAfter: const {'friends': (x: 300.0, y: 120.0)},
  );
  await h.placement.flushPendingPlacements();
}

void _recordTidy(LayoutHistoryHarness h) {
  // p3 is free: tidy offsets do not apply to a pinned person.
  h.placement.history.record(
    const TidyOffsetEntry(
      before: {'p3': (x: 18.0, y: -7.0)},
      after: {'p3': (x: -30.0, y: 22.0)},
    ),
  );
}

Offset _freePersonOffset(ConstellationCubit cubit) {
  final layout = cubit.graphSceneLayoutAlgorithm;
  expect(layout, isA<ConstellationOffsetLayout>());
  final point = (layout as ConstellationOffsetLayout).offsets['fp:p3']!;
  return Offset(point.x, point.y);
}

void main() {
  testWidgets('a remounted Field keeps the drag and its magnet through '
      'catch-up, undo and redo until its own close', (tester) async {
    final server = LayoutHistoryServer();
    final before = server.anchors[arrangePersonOne];
    final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
    await tester.runAsync(() => _dragWithMagnet(h));
    expect(server.anchors[arrangePersonOne], arrangePosition(7, 2));
    expect(server.batches, hasLength(1));
    final generation = h.fixture.store.current.generation;
    final b = (await tester.runAsync(() => openHistoryField(h)))!;
    await tester.runAsync(h.cubit.close);
    final reads = server.fetchAttempts;
    await tester.runAsync(
      () => h.fixture.store.requestRefresh(ConstellationRefreshReason.catchUp),
    );
    expect(server.fetchAttempts, greaterThan(reads));
    expect(h.fixture.store.current.generation, generation);
    expect(b.canUndoArrangement, isTrue);
    await pumpArrangeBody(tester, b, arrangeV2Enabled: true);
    await tester.tap(find.byKey(const Key('constellation.camera.arrange')));
    await tester.pumpAndSettle();
    final undo = find.byKey(const Key('constellation.arranging.undo'));
    final redo = find.byKey(const Key('constellation.arranging.redo'));
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);

    expect(await tester.runAsync(b.undoArrangement), isTrue);
    await tester.pumpAndSettle();
    expect(server.batches, hasLength(2));
    expect(server.anchors[arrangePersonOne], before);
    expect(tester.widget<IconButton>(redo).onPressed, isNotNull);
    final restored = b.tagMagnets['friends'];
    expect(await tester.runAsync(b.redoArrangement), isTrue);
    await tester.pumpAndSettle();
    expect(server.batches, hasLength(3));
    expect(server.anchors[arrangePersonOne], arrangePosition(7, 2));
    expect(restored, const Offset(100, 120));
    expect(b.tagMagnets['friends'], const Offset(300, 120));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(b.close);
    expect(h.placement.tagMagnetUndo, isNull);
    expect(await tester.runAsync(h.placement.undo), isTrue);
    expect(server.anchors[arrangePersonOne], before);
    expect(b.tagMagnets['friends'], const Offset(300, 120));
    expect(tester.takeException(), isNull);
  });

  test(
    'a bundled drag keeps its magnet handler until the replacement closes '
    'and then undoes only the anchor',
    () async {
      final server = LayoutHistoryServer();
      final before = server.anchors[arrangePersonOne];
      final h = await layoutHistoryHarness(server);
      final b = await openHistoryField(h);
      await h.cubit.close();
      final attachedAfterOldClose = h.placement.tagMagnetUndo != null;
      b.placeTagMagnet(
        tagId: 'friends',
        position: const Offset(300, 120),
        tagsOfPerson: (_) => const {},
      );
      await _dragWithMagnet(h);
      expect(server.anchors[arrangePersonOne], arrangePosition(7, 2));
      expect(b.tagMagnets['friends'], const Offset(300, 120));
      expect(h.placement.history.length, 1);
      final drag = h.placement.history.nextUndo! as AnchorBatchEntry;
      expect(drag.tagMagnetsBefore?['friends'], (x: 100.0, y: 120.0));

      // The first and only replay is after disposal, not a redo's inverse.
      await b.close();
      expect(h.placement.tagMagnetUndo, isNull);
      expect(await h.placement.undo(), isTrue);
      expect(server.batches, hasLength(2));
      expect(server.anchors[arrangePersonOne], before);
      expect(b.tagMagnets['friends'], const Offset(300, 120));
      expect(
        attachedAfterOldClose,
        isTrue,
        reason: 'Only the replacement Field can detach its magnet handler',
      );
    },
  );

  test(
    'tidy replay follows the replacement Field and detaches on close',
    () async {
      final h = await layoutHistoryHarness(LayoutHistoryServer());
      _recordTidy(h);
      final b = await openHistoryField(h);
      await h.cubit.close();
      expect(await b.undoArrangement(), isTrue);
      expect(_freePersonOffset(b), const Offset(18, -7));
      expect(await b.redoArrangement(), isTrue);
      expect(_freePersonOffset(b), const Offset(-30, 22));
      await b.close();
      expect(h.placement.history.applyTidyOffsets, isNull);
    },
  );

  test(
    'stale and repeated closes leave both callbacks with the newest Field',
    () async {
      final h = await layoutHistoryHarness(LayoutHistoryServer());
      await _dragWithMagnet(h);
      _recordTidy(h);
      final b = await openHistoryField(h);
      await b.close();
      final c = await openHistoryField(h);
      await b.close();
      await h.cubit.close();
      expect(await c.undoArrangement(), isTrue);
      expect(_freePersonOffset(c), const Offset(18, -7));
      expect(await c.undoArrangement(), isTrue);
      expect(c.tagMagnets['friends'], const Offset(100, 120));
      await c.close();
      expect(h.placement.tagMagnetUndo, isNull);
      expect(h.placement.history.applyTidyOffsets, isNull);
    },
  );
}
