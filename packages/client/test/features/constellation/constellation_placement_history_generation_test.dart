import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/field_viewer_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Switching the mounted Field keeps pending favourite and placement writes on the original bearer',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        final save = h.alice.snapshotGate = Completer<void>();
        final apply = h.alice.applyGate = Completer<void>();
        var saved = false;
        unawaited(
          h.field.saveFavouriteLayout().then((_) {
            saved = true;
          }),
        );
        await h.pump();
        expect(h.alice.favourite, isNotNull);
        expect(saved, isFalse);
        void place(String id) => h.placement.place(
          parent: ConstellationAnchorTarget.person(id),
          companions: const [],
          position: arrangePosition(30, 40),
          saveManualHistory: false,
        );
        place('a-0');
        await h.pump();
        expect(h.count('a', 'ConstellationAnchorsApply'), 1);
        place('a-1'); // queued behind the first acknowledgement
        await h.pump();
        expect(h.placement.history.canUndo, isTrue);
        Iterable<String> targets() => h.alice.batches.expand(
          (batch) => batch.map((op) => op['targetId'] as String),
        );
        expect(targets(), ['a-0']);
        await h.switchViewer();
        save.complete();
        apply.complete();
        await h.pump();
        await h.refreshBob();
        expect(saved, isTrue);
        expect(h.count('a', 'ConstellationLayoutSnapshotSave'), 1);
        expect(h.count('b', 'ConstellationLayoutSnapshotSave'), 0);
        expect(h.count('b', 'ConstellationAnchorsApply'), 0);
        expect(
          targets(),
          ['a-0', 'a-1'],
          reason:
              'The second placement must survive the pending first acknowledgement',
        );
        expect(h.count('a', 'ConstellationAnchorsApply'), 2);
        expect(h.placement.history.canUndo, isFalse);
        expect(h.field.canUndoArrangement, isFalse);
        expect(h.field.viewerId, 'b');
      });
    },
  );

  group('viewer generation', () {
    late LayoutHistoryServer server;
    late LayoutHistoryHarness h;

    setUp(() async {
      server = LayoutHistoryServer();
      h = await layoutHistoryHarness(server);
    });

    Completer<void> holdResponse() {
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      return gate;
    }

    Future<void> waitForApply() {
      final started = Completer<void>();
      server.onApply = () {
        server.onApply = null;
        started.complete();
      };
      return started.future.timeout(const Duration(seconds: 5));
    }

    Future<void> waitForSnapshot({required bool restore}) {
      final started = Completer<void>();
      if (restore) {
        server.onRestore = (_) => started.complete();
      } else {
        server.onSave = () => started.complete();
      }
      return started.future.timeout(const Duration(seconds: 5));
    }

    Future<void> switchViewer() async {
      final generation = h.fixture.store.current.generation;
      h.fixture.account.add('next-viewer');
      await h.fixture.ready();
      expect(h.fixture.store.current.generation, greaterThan(generation));
      expect(
        h.placement.current.generation,
        h.fixture.store.current.generation,
      );
    }

    void drag(double x) => h.placement.place(
      parent: arrangePersonOne,
      position: arrangePosition(x, 2),
      companions: const [],
    );

    Future<void> acceptedDrag(double x) async {
      final count = server.batches.length;
      drag(x);
      await h.placement.flushPendingPlacements();
      expect(server.batches, hasLength(count + 1));
      expect(server.anchors[arrangePersonOne], arrangePosition(x, 2));
      expect(h.placement.history.canUndo, isTrue);
    }

    Future<void> expectEmptyHistory() async {
      final batches = server.batches.length;
      final history = h.placement.history;
      final enabled = (history.canUndo, history.canRedo);
      final undo = await h.placement.undo();
      final redo = await h.placement.redo();
      expect(enabled, (false, false));
      expect(undo, isFalse);
      expect(redo, isFalse);
      expect(server.batches, hasLength(batches));
    }

    test(
      'a new viewer inherits neither stack nor any inverse writes',
      () async {
        await acceptedDrag(3);
        await acceptedDrag(6);
        expect(await h.placement.undo(), isTrue);
        expect(h.placement.history.canUndo, isTrue);
        expect(h.placement.history.canRedo, isTrue);

        final batches = server.batches.length;
        await switchViewer();
        final history = h.placement.history;
        expect(
          (history.canUndo, history.canRedo),
          (false, false),
          reason: 'The account change itself must clear both stacks',
        );
        expect(server.batches, hasLength(batches));
        final next = await openHistoryField(h);
        await h.cubit.close();
        await expectEmptyHistory();
        expect(server.batches, hasLength(batches));
        expect(next.canUndoArrangement, isFalse);
        expect(next.canRedoArrangement, isFalse);
      },
    );

    test('a late drag acknowledgement leaves no undoable positions', () async {
      // Keep an accepted step beneath the pending one: merely rolling back
      // the outbox on account change must not expose that older drag.
      await acceptedDrag(3);
      final gate = server.applyGate = holdResponse();
      final received = waitForApply();
      drag(6);
      final settlement = h.placement.flushPendingPlacements();
      await received;
      expect(server.batches, hasLength(2));
      expect(server.anchors[arrangePersonOne], arrangePosition(3, 2));
      await switchViewer();
      final next = await openHistoryField(h);
      await h.cubit.close();
      final confirmed = next.state.confirmedProjection;
      expect(confirmed, isNotNull);
      gate.complete();
      await settlement;
      expect(next.state.confirmedProjection, confirmed);
      expect(server.anchors[arrangePersonOne], arrangePosition(6, 2));
      await expectEmptyHistory();
      expect(next.state.hasPendingPlacementWrite, isFalse);
      expect(next.canUndoArrangement, isFalse);
    });

    for (final restore in [false, true]) {
      final action = restore ? 'snapshot restore' : 'favourite save';
      test('a successful late $action cannot create an undo step', () async {
        final source = server.seed(
          kind: 1,
          createdAt: DateTime.utc(2026, 10, 20),
          at: {arrangePersonOne: arrangePosition(8, 2)},
        );
        final gate = server.snapshotGate = holdResponse();
        final received = waitForSnapshot(restore: restore);
        final pending = restore
            ? h.placement.restoreLayoutSnapshot(source.id).then<void>((_) {})
            : h.placement.saveFavourite();
        await received;
        if (restore) {
          expect(server.events.last, 'restore:${source.id}');
          expect(server.anchors, source.anchors);
        } else {
          expect(server.favourite?.anchors, server.anchors);
        }
        await switchViewer();
        expect(h.placement.history.canUndo, isFalse);
        gate.complete();
        await pending;
        expect(h.placement.history.canUndo, isFalse);
        expect(h.placement.history.canRedo, isFalse);
      });
    }

    for (final redo in [false, true]) {
      final direction = redo ? 'redo' : 'undo';
      for (final reject in [false, true]) {
        final outcome = reject ? 'rejected' : 'accepted';
        test(
          'a late $direction ($outcome) cannot carry history across accounts',
          () async {
            await acceptedDrag(3);
            await acceptedDrag(6);
            if (redo) expect(await h.placement.undo(), isTrue);
            final batches = server.batches.length;
            final before = server.anchors[arrangePersonOne];
            final gate = server.applyGate = holdResponse();
            server.rejectApply = reject;
            final received = waitForApply();
            final pending = redo ? h.placement.redo() : h.placement.undo();
            await received;
            final settlement = h.placement.flushPendingPlacements();
            expect(server.batches, hasLength(batches + 1));
            expect(server.anchors[arrangePersonOne], before);
            await switchViewer();
            gate.complete();
            await pending;
            await settlement;
            expect(
              server.anchors[arrangePersonOne],
              reject ? before : arrangePosition(redo ? 6 : 3, 2),
            );
            expect(h.placement.history.canUndo, isFalse);
            expect(h.placement.history.canRedo, isFalse);
          },
        );
      }

      // Unlike an anchor apply, a snapshot history write is not cancelled
      // by the outbox. Test the inverse arriving on an otherwise empty stack.
      test(
        'a late snapshot $direction cannot repopulate the opposite stack',
        () async {
          final source = server.seed(
            kind: 1,
            createdAt: DateTime.utc(2026, 10, 20),
            at: {arrangePersonOne: arrangePosition(8, 2)},
          );
          expect(await h.placement.restoreLayoutSnapshot(source.id), isTrue);
          if (redo) expect(await h.placement.undo(), isTrue);
          server.events.clear();
          final gate = server.snapshotGate = holdResponse();
          final received = waitForSnapshot(restore: true);
          final pending = redo ? h.placement.redo() : h.placement.undo();
          await received;
          expect(server.events.last, startsWith('restore:'));
          await switchViewer();
          gate.complete();
          await pending;
          expect(h.placement.history.canUndo, isFalse);
          expect(h.placement.history.canRedo, isFalse);
        },
      );
    }
  });
}
