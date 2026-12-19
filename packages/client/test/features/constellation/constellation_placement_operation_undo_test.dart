import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/placement_overlay.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_placement_marker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/field_tag_hull.dart';
import 'fixtures/tag_move_wire.dart';

typedef _Target = ConstellationAnchorTarget;
typedef _Position = ConstellationAnchorPosition;
typedef _Op = ConstellationAnchorApplyOp;

const _remote = _Position(xUnits: -8, yUnits: -4, coordinateSpaceVersion: 1);

final class _Apply {
  _Apply(this.ops);
  final List<_Op> ops;
  final reply = Completer<ConstellationAnchorApplyResult>();
}

/// FULL reads and delayed writes share the same rows. A commit can reach a
/// subsequent read even when the response to the original apply was lost.
final class _Server
    implements ConstellationRepositoryPort, ConstellationAnchorRepositoryPort {
  _Server(int count) {
    for (var i = 0; i < count; i++) {
      final target = ConstellationAnchorTarget.person('p$i');
      targets.add(target);
      // A direct contact without a pin needs a DELETE on undo.
      if (i == 1) continue;
      put(
        target,
        _Position(
          xUnits: 1.0 + i % 21,
          yUnits: 1.0 + i ~/ 21,
          coordinateSpaceVersion: 1,
        ),
      );
    }
  }

  final targets = <_Target>[];
  final rows = <_Target, ConstellationAnchor>{};
  final calls = <_Apply>[];
  var _sequence = 0;
  ConstellationAnchorRevision get revision =>
      ConstellationAnchorRevision(BigInt.from(_sequence));

  void put(_Target target, _Position position) {
    _sequence++;
    rows[target] = ConstellationAnchor(
      target: target,
      position: position,
      revision: revision,
      placedAt: DateTime.utc(2026, 11),
    );
  }

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    final people = [
      for (final t in targets) ConstellationPerson(id: t.id, displayName: t.id),
    ];
    return ConstellationField(
      loadedAt: DateTime.utc(2026, 11),
      context: '',
      peers: people,
      directContactIds: [for (final p in people) p.id],
      edges: [
        for (final p in people)
          ConstellationTrustEdgeEntity(src: kRefEgo.id, dst: p.id, tier: 1),
      ],
      anchorProjection: ConstellationAnchorProjection(
        revision: revision,
        anchors: rows.values.toList(),
        pinnedPeers: [
          for (final p in people)
            if (rows.containsKey(ConstellationAnchorTarget.person(p.id))) p,
        ],
        pinnedRequests: const [],
        supportPeers: const [],
        supportEdges: const [],
        serverFilteredBeaconIds: const [],
        serverFilteredBeaconCount: 0,
      ),
    );
  }

  @override
  Future<ConstellationAnchorApplyResult> apply({
    required List<_Op> ops,
    required ConstellationFieldMembershipFilters params,
  }) {
    final call = _Apply(ops);
    calls.add(call);
    return call.reply.future;
  }

  ConstellationAnchorApplyResult execute(
    _Apply call, {
    Map<_Target, String> rejected = const {},
  }) {
    final before = revision;
    final results = <ConstellationAnchorOpResult>[];
    for (final op in call.ops) {
      final stale =
          op.ifRevision != null && op.ifRevision != rows[op.target]?.revision;
      final reason = rejected[op.target] ?? (stale ? 'conflict' : null);
      if (reason != null) {
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            target: op.target,
            status: ConstellationAnchorOpStatus.rejected,
            reason: reason,
          ),
        );
        continue;
      }
      if (op.kind == ConstellationAnchorOpKind.delete) {
        rows.remove(op.target);
        _sequence++;
      } else {
        put(op.target, op.position!);
      }
      results.add(
        ConstellationAnchorOpResult(
          clientOpId: op.clientOpId,
          target: op.target,
          status: ConstellationAnchorOpStatus.ok,
          resultingTargetRevision: revision,
          anchor: rows[op.target],
        ),
      );
    }
    return ConstellationAnchorApplyResult(
      beforeRevision: before,
      afterRevision: revision,
      results: results,
    );
  }

  @override
  Future<String> saveLayoutSnapshot({
    required String reason,
    required String clientOpId,
  }) async => 'manual';

  @override
  Future<String> restoreLayoutSnapshot({
    required String snapshotId,
    required String clientOpId,
  }) => throw UnimplementedError();

  @override
  Future<ConstellationAnchorResetResult> reset({
    required String clientOpId,
    bool saveHistory = false,
  }) => throw UnimplementedError();
}

final class _Drag {
  _Drag(this.tester, int count) : server = _Server(count);

  final WidgetTester tester;
  final _Server server;
  final clock = FakeClockPort();
  final wakeUp = FakeWakeUpPort();
  late final ConstellationStoreFixture fixture;
  late final ConstellationPlacementCase placement;
  late final ConstellationCubit cubit;
  final before = <_Target, _Position?>{};
  final historySizes = <int>[];
  List<_Apply> get calls => server.calls;
  int get depth => placement.history.length;
  Map<_Target, _Position> get confirmed => {
    for (final a
        in fixture.store.current.field!.resolvedAnchorProjection.anchors)
      a.target: a.position,
  };

  final sync = buildTestRealtimeSync();

  ConstellationPlacementCase newPlacement() {
    final outbox = ConstellationPlacementCase(
      server,
      fixture.store,
      clock,
      wakeUp,
      realtime: sync.case_,
      env: const Env.fromEnvironment(),
      logger: Logger('GroupPlacementUndo'),
    );
    addTearDown(outbox.dispose);
    return outbox;
  }

  Future<ConstellationCubit> openField(
    ConstellationPlacementCase outbox,
  ) async {
    final field = ConstellationCubit(
      case_: fixture.store,
      placementCase: outbox,
      viewer: kRefEgo,
    );
    addTearDown(field.close);
    await field.stream.firstWhere((s) => s.status is StateIsSuccess);
    await pumpConstellationBody(
      tester,
      field,
      size: kPhoneSurface,
      disableAnimations: true,
    );
    await tester.pumpAndSettle();
    return field;
  }

  Future<void> start() async {
    addTearDown(sync.port.dispose);
    fixture = ConstellationStoreFixture(
      server,
      accountId: kRefEgo.id,
      realtime: sync.case_,
    );
    placement = newPlacement();
    cubit = await openField(placement);
    final selection = tester.constellationSelectionUnderTest()
      ..enterArranging()
      ..addAll(server.targets);
    await tester.pump();
    final original = confirmed;
    for (final target in server.targets) {
      before[target] = original[target];
    }
    expect(original, hasLength(server.targets.length - 1));
    expect(before.values, contains(null));
    expect(depth, 0);
    final subscription = placement.history.changes.listen(
      (_) => historySizes.add(depth),
    );
    addTearDown(subscription.cancel);
    final grabbed = server.targets.first;
    final nodeId = 'fp:${grabbed.id}';
    final start = cubit.graphController.getPositionOrNullForId(nodeId)!;
    final end = start + const Offset(45, 28);
    cubit
      ..beginDragExisting(
        target: grabbed,
        group: selection.state.dragGroupFor(grabbed),
      )
      ..updateDragPresentation(nodeId: nodeId, sceneCentre: end);
    await cubit.onExistingNodeDrop(target: grabbed, sceneCentre: end);
    await pump();
    expect(calls.single.ops, hasLength(400));
    for (final op in calls.single.ops) {
      expect(op.position, isNotNull);
      expect(op.position, isNot(before[op.target]), reason: op.target.id);
    }
    expect(
      calls.single.ops.map((op) => op.kind),
      everyElement(ConstellationAnchorOpKind.upsert),
    );
  }

  Future<void> pump() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    historySizes.add(depth);
  }

  Future<void> answer({Map<_Target, String> rejected = const {}}) async {
    final call = calls.last;
    call.reply.complete(server.execute(call, rejected: rejected));
    await pump();
  }

  /// Read the local grouping key while the apply is outstanding. The wire
  /// carries only per-write IDs, so match each write back to its outbox slot.
  String get inFlightOperationToken {
    final tokens = <String>{};
    for (final write in calls.last.ops) {
      final local = placement.current.targets[write.target]!.inFlight!.op;
      expect(local.clientOpId, write.clientOpId);
      tokens.add(local.clusterId);
    }
    expect(tokens, hasLength(1));
    expect(tokens.single, isNotEmpty);
    return tokens.single;
  }

  Future<_Target> secondChunk({
    Map<_Target, String> rejected = const {},
  }) async {
    await answer(rejected: rejected);
    expect(calls.map((c) => c.ops.length), [400, 1]);
    final writes = calls.expand((c) => c.ops);
    expect(writes.map((op) => op.target), unorderedEquals(server.targets));
    expect(writes.map((op) => op.clientOpId).toSet(), hasLength(401));
    expect(calls.last.ops.single.kind, ConstellationAnchorOpKind.upsert);
    return calls.last.ops.single.target;
  }

  Future<_Target> rejectLast() async {
    final target = await secondChunk();
    await answer(rejected: {target: 'target_unavailable'});
    expect(cubit.placementCues.cues, {target: PlacementCue.notSaved});
    final saved = confirmed;
    for (final op in calls.first.ops) {
      expect(saved[op.target], op.position, reason: op.target.id);
    }
    expect(saved[target], before[target]);
    return target;
  }

  Future<void> moveRemotely(_Target target) async {
    server.put(target, _remote);
    await fixture.store.requestRefresh(ConstellationRefreshReason.load);
    await pump();
    expect(confirmed[target], _remote);
  }

  Future<void> dragOne(ConstellationCubit field, _Target target) async {
    tester.constellationSelectionUnderTest().clearTargets();
    final id = 'fp:${target.id}';
    final end =
        field.graphController.getPositionOrNullForId(id)! +
        const Offset(36, 22);
    field
      ..beginDragExisting(target: target)
      ..updateDragPresentation(nodeId: id, sceneCentre: end);
    await field.onExistingNodeDrop(target: target, sceneCentre: end);
    await pump();
  }

  Future<_Position> settleLocalMove(
    ConstellationCubit field,
    _Target target,
  ) async {
    final previous = confirmed[target];
    final offset = calls.length;
    await dragOne(field, target);
    expect(calls, hasLength(offset + 1));
    final op = calls.last.ops.single;
    expect(op.target, target);
    expect(op.position, isNot(previous));
    await answer();
    expect(confirmed[target], op.position);
    expect(server.rows[target]?.position, op.position);
    expect(field.placementCues.cues, isEmpty);
    return op.position!;
  }

  Future<ConstellationAnchorOpResult> loseTailReply() async {
    final lost = calls.last;
    final committed = server.execute(lost);
    lost.reply.completeError(TimeoutException('response lost after commit'));
    await pump();
    return committed.results.single;
  }

  Future<void> replayTail(ConstellationAnchorOpResult committed) async {
    final offset = calls.length;
    final lost = calls[1];
    cubit.retryPlacement(lost.ops.single.target);
    await pump();
    expect(calls, hasLength(offset + 1));
    final replay = calls.last;
    expect(replay.ops, lost.ops);
    replay.reply.complete(
      ConstellationAnchorApplyResult(
        beforeRevision: server.revision,
        afterRevision: server.revision,
        results: [committed.copyWith(replayed: true)],
      ),
    );
    await pump();
    expect(placement.current.targets, isEmpty);
  }

  /// Let one user undo run to completion, answering each physical apply.
  Future<void> undo({
    _Target? discarded,
    _Target? newer,
    _Position newerPosition = _remote,
    Map<_Target, _Position> retryBaselines = const {},
  }) async {
    final offset = calls.length;
    final result = cubit.undoArrangement();
    await pump();
    for (var i = 0; i < 2 && !calls.last.reply.isCompleted; i++) {
      expect(calls.last.ops.length, inInclusiveRange(1, 400));
      await answer();
    }
    final writes = calls.skip(offset).expand((c) => c.ops);
    if (newer != null) {
      expect(server.rows[newer]?.position, newerPosition);
      expect(confirmed[newer], newerPosition);
    }
    if (discarded != null) {
      expect(writes.map((op) => op.target), isNot(contains(discarded)));
    }
    final baseline = {...before, ...retryBaselines};
    final expected = {...baseline}
      ..remove(discarded)
      ..remove(newer);
    expect(
      writes.where((op) => op.target != newer).map((op) => op.target),
      unorderedEquals(expected.keys),
    );
    for (final op in writes) {
      if (op.target == newer) continue; // a guarded write may be refused
      expect(
        op.kind,
        expected[op.target] == null
            ? ConstellationAnchorOpKind.delete
            : ConstellationAnchorOpKind.upsert,
      );
      expect(op.position, expected[op.target], reason: op.target.id);
    }
    expect(confirmed, {
      for (final t in server.targets)
        if (t == newer)
          t: newerPosition
        else if (baseline[t] != null)
          t: baseline[t],
    });
    final ok = await result;
    if (newer == null) expect(ok, isTrue);
    expect(cubit.canUndoArrangement, isFalse);
  }
}

Future<_Drag> _drop(WidgetTester tester, {int count = 401}) async {
  final drag = _Drag(tester, count);
  await drag.start();
  return drag;
}

void main() {
  for (final refusal in ['conflict', 'reset']) {
    testWidgets(
      'Automatic group placement rolls back other destinations on a $refusal and keeps the remote move',
      (tester) async {
        final h = _Drag(tester, 5);
        addTearDown(h.sync.port.dispose);
        h.fixture = ConstellationStoreFixture(
          h.server,
          accountId: kRefEgo.id,
          realtime: h.sync.case_,
        );
        h.placement = h.newPlacement();
        final field = h.cubit = await h.openField(h.placement);
        final baseline = h.confirmed;
        final selection = tester.constellationSelectionUnderTest()
          ..enterArranging();
        await tester.pumpAndSettle();
        expect(selection.state.isEmpty, isTrue);
        // Enter at the command boundary so this race is exercised even before
        // the new navigation is available. Apply uses the actual preview bar.
        field.previewRearrangeAll();
        final bar = find.byType(ConstellationRearrangePreviewBar);
        for (var i = 0; i < 60 && bar.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(bar, findsOneWidget);
        await tester.tap(
          find.byKey(const Key('constellation-rearrange-apply')),
        );
        await h.pump();
        final batch = h.calls.single;
        expect(batch.ops.length, greaterThanOrEqualTo(3));
        final target = batch.ops[batch.ops.length ~/ 2].target;
        await h.moveRemotely(target);
        await h.answer(rejected: {target: refusal});
        // If the client compensates the successful writes, acknowledge those
        // too. Do not retry the refused operation as part of this test.
        for (var i = 0; i < 8 && !h.calls.last.reply.isCompleted; i++) {
          await h.answer();
        }
        final expected = {...baseline, target: _remote};
        expect(h.confirmed[target], _remote);
        expect(h.server.rows[target]!.position, _remote);
        expect(
          h.depth,
          0,
          reason: 'a refused automatic group must not leave a phantom Undo',
        );
        expect(field.canUndoArrangement, isFalse);
        expect(
          h.confirmed,
          expected,
          reason: 'no destination from the refused group survives',
        );
        expect({
          for (final row in h.server.rows.values) row.target: row.position,
        }, expected);
      },
    );
  }

  testWidgets(
    'Arrange group movement: a tag drag and a keyboard nudge each undo as one three-person batch',
    (tester) => withReplayedTagMove(tester, (
      h,
      move,
      batch,
      checkDropped,
    ) async {
      final history = h.placement.history;
      expect(history.length, 1);
      checkDropped();
      final marker =
          tester
                .widget<FocusableActionDetector>(
                  find
                      .ancestor(
                        of: hullNode('ann'),
                        matching: find.byType(FocusableActionDetector),
                      )
                      .first,
                )
                .focusNode!
            ..requestFocus();
      await tester.pumpAndSettle();
      expect(marker.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await flushHullDragWrites(tester);
      expect(
        history.length,
        2,
        reason: 'the nudge after redo is one independent undo entry',
      );
      const group = ['ann', 'bob', 'cid'];
      expect(batch(4).map((op) => op['targetId']), unorderedEquals(group));
      expect(await h.cubit.undoArrangement(), isTrue);
      await flushHullDragWrites(tester);
      expect(batch(5).map((op) => op['targetId']), unorderedEquals(group));
      checkDropped();
    }),
  );
  setUpAll(loadBundledBodyFont);

  group('Group placement undo', () {
    testWidgets('400 destinations become undoable only on acknowledgement', (
      tester,
    ) async {
      final drag = await _drop(tester, count: 400);
      final pending = drag.depth;
      await drag.answer();
      expect(drag.calls, hasLength(1));
      expect(
        drag.calls.single.ops.map((op) => op.target),
        unorderedEquals(drag.server.targets),
      );
      expect(drag.depth, 1);
      await drag.undo();
      expect(
        pending,
        0,
        reason: 'Undo must not be published before the apply succeeds',
      );
    });

    testWidgets(
      'the 400 writes and the final write carry the same local drag token',
      (tester) async {
        final drag = await _drop(tester);
        final firstToken = drag.inFlightOperationToken;
        await drag.secondChunk();
        final tailToken = drag.inFlightOperationToken;
        await drag.answer();
        expect(
          tailToken,
          firstToken,
          reason: 'Splitting an apply must not start a new local operation',
        );
      },
    );

    testWidgets(
      '401 destinations share one undo across both acknowledgements',
      (tester) async {
        final drag = await _drop(tester);
        await drag.secondChunk();
        final pending = drag.depth;
        await drag.answer();
        expect(drag.placement.current.targets, isEmpty);
        expect(drag.depth, 1);
        expect(pending, 0);
        expect(drag.historySizes, everyElement(lessThanOrEqualTo(1)));
        await drag.undo();
      },
    );

    // The operation token is local, not the per-write clientOpId. Distinguish
    // gesture identity from simply combining all outstanding writes.
    testWidgets(
      'a separate drag while the tail is in flight keeps its own undo',
      (tester) async {
        final drag = await _drop(tester);
        final groupToken = drag.inFlightOperationToken;
        await drag.secondChunk();
        final first = drag.calls.first.ops.first;
        await drag.dragOne(drag.cubit, first.target);
        final pending = drag.depth;
        await drag.answer();
        expect(drag.calls, hasLength(3));
        expect(drag.calls.last.ops.single.target, first.target);
        expect(drag.inFlightOperationToken, isNot(groupToken));
        expect(drag.depth, 1);
        await drag.answer();
        expect(drag.depth, 2);
        expect(drag.confirmed[first.target], isNot(first.position));
        final undo = drag.cubit.undoArrangement();
        await drag.pump();
        final inverse = drag.calls.last.ops.single;
        expect(inverse.target, first.target);
        expect(inverse.position, first.position);
        await drag.answer();
        expect(await undo, isTrue);
        expect(drag.depth, 1);
        expect(pending, 0);
      },
    );

    testWidgets(
      'only the rejected tail offers Retry and Discard; no partial undo',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.rejectLast();
        final graph = drag.cubit.graphController;
        graph.jumpToPosition(
          graph.getPositionOrNullForId('fp:${target.id}')!,
          resetScale: true,
        );
        await tester.pumpAndSettle();
        final marker = find.byKey(
          ValueKey('constellation.placement.fp:${target.id}'),
        );
        expect(find.byType(ConstellationPlacementMarker), findsOneWidget);
        expect(marker, findsOneWidget);
        final l10n = L10n.of(tester.element(marker))!;
        await tester.tap(
          find.descendant(
            of: marker,
            matching: find.text(l10n.constellationPlacementNotSaved),
          ),
        );
        await tester.pump();
        for (final label in [
          l10n.constellationPlacementRetry,
          l10n.constellationPlacementDiscard,
        ]) {
          expect(
            find.descendant(of: marker, matching: find.text(label)),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        expect(drag.depth, 0);
        expect(drag.cubit.canUndoArrangement, isFalse);
      },
    );

    testWidgets('retry joins the accepted prefix in the original undo', (
      tester,
    ) async {
      final drag = await _drop(tester);
      final target = await drag.rejectLast();
      drag.cubit.retryPlacement(target);
      await drag.pump();
      expect(drag.calls, hasLength(3));
      final awaitingRetry = drag.depth;
      final retry = drag.calls.last.ops.single;
      expect(retry.target, target);
      expect(retry.position, drag.calls[1].ops.single.position);
      await drag.answer();
      expect(drag.cubit.placementCues.cues, isEmpty);
      expect(drag.depth, 1);
      await drag.undo();
      expect(awaitingRetry, 0);
      expect(drag.historySizes, everyElement(lessThanOrEqualTo(1)));
    });

    testWidgets('discard finalises only the 400 accepted destinations', (
      tester,
    ) async {
      final drag = await _drop(tester);
      final target = await drag.rejectLast();
      final pending = drag.depth;
      drag.cubit.discardPlacement(target);
      await drag.pump();
      expect(drag.calls, hasLength(2));
      expect(drag.cubit.placementCues.cues, isEmpty);
      expect(drag.depth, 1);
      await drag.undo(discarded: target);
      expect(
        pending,
        0,
        reason: 'Only Discard resolves the rejected destination',
      );
    });

    testWidgets(
      'two rejected chunks never offer undo and all targets remain unsaved',
      (tester) async {
        final drag = await _drop(tester);
        final refused = {
          for (final t in drag.server.targets) t: 'target_unavailable',
        };
        await drag.secondChunk(rejected: refused);
        await drag.answer(rejected: refused);
        expect(drag.cubit.placementCues.cues, {
          for (final t in drag.server.targets) t: PlacementCue.notSaved,
        });
        expect(drag.depth, 0);
        expect(drag.cubit.canUndoArrangement, isFalse);
        expect(drag.historySizes, everyElement(0));
      },
    );

    for (final reason in ['conflict', 'reset']) {
      testWidgets(
        'retry after a middle $reason joins both chunks and preserves the concurrent undo baseline',
        (tester) async {
          final drag = await _drop(tester);
          final failed = drag.calls.first.ops[200];
          final target = failed.target;
          await drag.moveRemotely(target);
          await drag.secondChunk(rejected: {target: reason});
          await drag.answer();
          expect(drag.cubit.placementCues.cues, {
            target: PlacementCue.notSaved,
          });
          expect(drag.confirmed[target], _remote);
          drag.cubit.retryPlacement(target);
          await drag.pump();
          expect(drag.calls, hasLength(3));
          final retry = drag.calls.last.ops.single;
          expect(retry.target, target);
          expect(retry.position, failed.position);
          expect(retry.clientOpId, isNot(failed.clientOpId));
          expect(drag.confirmed[target], _remote);
          final pending = List.of(drag.historySizes);
          await drag.answer();
          expect(drag.cubit.placementCues.cues, isEmpty);
          expect(drag.confirmed, {
            for (final op in drag.calls.take(2).expand((c) => c.ops))
              op.target: op.position,
          });
          expect(drag.depth, 1);
          await drag.undo(retryBaselines: {target: _remote});
          expect(pending, everyElement(0));
          expect(drag.historySizes, everyElement(lessThanOrEqualTo(1)));
        },
      );

      testWidgets(
        '$reason in the first chunk preserves a concurrent move until and after discard',
        (tester) async {
          final drag = await _drop(tester);
          final target = drag.calls.first.ops[200].target;
          await drag.moveRemotely(target);
          await drag.secondChunk(rejected: {target: reason});
          await drag.answer();
          final pending = drag.depth;
          expect(drag.cubit.placementCues.cues, {
            target: PlacementCue.notSaved,
          });
          expect(drag.confirmed, {
            for (final op in drag.calls.expand((c) => c.ops))
              op.target: op.target == target ? _remote : op.position,
          });
          drag.cubit.discardPlacement(target);
          await drag.pump();
          expect(drag.depth, 1);
          expect(drag.confirmed[target], _remote);
          expect(pending, 0);
          await drag.undo(discarded: target, newer: target);
        },
      );
    }

    testWidgets(
      'undo of a settled group preserves a later acknowledged local drag',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.secondChunk();
        await drag.answer();
        expect(drag.placement.current.targets, isEmpty);
        expect(drag.cubit.canUndoArrangement, isTrue);
        // Both Fields write to the same local store. Keep independent undo
        // stacks so Undo selects the group, not the later single-node drag.
        final later = drag.newPlacement();
        final field = await drag.openField(later);
        final position = await drag.settleLocalMove(field, target);
        expect(later.current.targets, isEmpty);
        expect(later.history.length, 1);
        await drag.undo(newer: target, newerPosition: position);
        expect(later.history.length, 1);
      },
    );

    testWidgets(
      'a stale Retry after group settlement cannot resubmit over a later drag in the same Field',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.secondChunk();
        final committed = await drag.loseTailReply();
        void retry() => drag.cubit.retryPlacement(target);
        await drag.replayTail(committed);
        await drag.fixture.store.requestRefresh(
          ConstellationRefreshReason.load,
        );
        await drag.pump();
        expect(drag.confirmed[target], committed.anchor!.position);
        final settled = drag.depth;
        final position = await drag.settleLocalMove(drag.cubit, target);
        expect(drag.placement.current.targets, isEmpty);
        final count = drag.calls.length;
        retry();
        drag.clock.advance(const Duration(minutes: 1));
        drag.wakeUp.elapse(const Duration(minutes: 1));
        await drag.pump();
        expect(drag.calls, hasLength(count));
        expect(drag.confirmed[target], position);
        expect(drag.server.rows[target]?.position, position);
        expect(settled, 1);
        expect(drag.depth, 2, reason: 'One group and one newer local drag');
      },
    );

    testWidgets(
      'a lost group write replayed after a later local drag cannot rewind that drag',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.secondChunk();
        final committed = await drag.loseTailReply();
        // A second local outbox can settle while the first is waiting for
        // replay; a single outbox serialises writes to the same target.
        final later = drag.newPlacement();
        final field = await drag.openField(later);
        final position = await drag.settleLocalMove(field, target);
        expect(position, isNot(committed.anchor!.position));
        expect(later.current.targets, isEmpty);
        await drag.replayTail(committed);
        expect(drag.confirmed[target], position);
        expect(drag.server.rows[target]?.position, position);
        expect(drag.placement.current.targets, isEmpty);
        expect(drag.depth, 1);
        await drag.undo(newer: target, newerPosition: position);
      },
    );

    testWidgets(
      'undo leaves a newer remote move intact and restores the other 400',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.secondChunk();
        await drag.answer();
        await drag.moveRemotely(target);
        await drag.undo(newer: target);
      },
    );

    testWidgets(
      'replaying a lost final response cannot replace a newer move or split undo',
      (tester) async {
        final drag = await _drop(tester);
        final target = await drag.secondChunk();
        final committed = await drag.loseTailReply();
        await drag.moveRemotely(target);
        final pending = drag.depth;
        await drag.replayTail(committed);
        expect(drag.confirmed[target], _remote);
        expect(drag.placement.current.targets, isEmpty);
        expect(drag.depth, 1);
        expect(pending, 0);
        await drag.undo(newer: target);
      },
    );

    testWidgets(
      'a viewer switch abandons an unfinished group even if the last apply succeeds',
      (tester) async {
        final drag = await _drop(tester);
        await drag.secondChunk();
        final pending = drag.depth;
        final generation = drag.fixture.store.current.generation;
        final notices = <Object>[];
        final subscription = drag.cubit.lazyWriteNotices.listen(notices.add);
        addTearDown(subscription.cancel);
        drag.fixture.account.add('another-viewer');
        await drag.pump();
        expect(drag.fixture.store.current.generation, greaterThan(generation));
        await drag.answer();
        drag.clock.advance(const Duration(minutes: 1));
        drag.wakeUp.elapse(const Duration(minutes: 1));
        await drag.pump();
        expect(drag.depth, 0);
        expect(drag.cubit.canUndoArrangement, isFalse);
        expect(drag.placement.current.targets, isEmpty);
        expect(drag.cubit.placementCues.cues, isEmpty);
        expect(notices, isEmpty);
        expect(
          drag.fixture.store.current.field?.resolvedAnchorProjection.anchors ??
              const [],
          isEmpty,
        );
        expect(
          pending,
          0,
          reason: 'The outgoing viewer never completed the gesture',
        );
      },
    );
  });
}
