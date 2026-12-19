import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_tag_hull_drag_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_arrange_harness.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'redo restores only the unchanged pin when another device has repinned a person',
    (tester) async {
      final repinned = ConstellationAnchorTarget.person('ann');
      final untouched = ConstellationAnchorTarget.person('cid');
      final wire = _PlacementWire();
      await withHullDragField(
        tester,
        (h) async {
          final cubit = h.cubit;
          expect(cubit.isAnchored(repinned), isFalse);
          expect(cubit.isAnchored(untouched), isFalse);
          final start = cubit.graphController.getPositionOrNullForId('fp:ann')!;
          final end = start + const Offset(45, 28);
          h.selection.addAll([repinned, untouched]);
          cubit
            ..beginDragNew(
              target: repinned,
              group: h.selection.state.dragGroupFor(repinned),
            )
            ..updateDragPresentation(nodeId: 'fp:ann', sceneCentre: end);
          await cubit.onExistingNodeDrop(target: repinned, sceneCentre: end);
          await flushHullDragWrites(tester);
          expect(cubit.isAnchored(repinned), isTrue);
          expect(cubit.isAnchored(untouched), isTrue);
          final original = h.server.anchors[repinned]!;
          final toRestore = h.server.anchors[untouched]!;

          final beforeUndo = wire.exchanges.length;
          expect(await cubit.undoArrangement(), isTrue);
          await flushHullDragWrites(tester);
          final deletes = wire.exchanges.skip(beforeUndo).toList();
          expect(
            deletes.map((e) => e.op.target),
            unorderedEquals([repinned, untouched]),
          );
          final deletionRevisions = <String, String>{};
          for (final (op: undo, result: deleted) in deletes) {
            expect(undo.kind, ConstellationAnchorOpKind.delete);
            expect(deleted.status, ConstellationAnchorOpStatus.ok);
            expect(deleted.resultingTargetRevision, isNotNull);
            deletionRevisions[undo.target.id] = deleted.resultingTargetRevision!
                .toDecimalString();
          }
          expect(deletionRevisions.values.toSet(), hasLength(2));
          expect(h.server.anchors, isNot(contains(repinned)));
          expect(h.server.anchors, isNot(contains(untouched)));
          expect(cubit.canRedoArrangement, isTrue);

          final newer = arrangePosition(-2, -3);
          expect(newer, isNot(original));
          await wire.commit(h.server, [
            ConstellationAnchorApplyOp(
              clientOpId: 'other-device-placement',
              kind: ConstellationAnchorOpKind.upsert,
              target: repinned,
              position: newer,
            ),
          ]);
          expect(h.server.anchors[repinned], newer);
          // No refresh or real-time hint has delivered the other device's pin.
          expect(cubit.isAnchored(repinned), isFalse);
          expect(cubit.isAnchored(untouched), isFalse);

          final beforeRedo = wire.exchanges.length;
          await cubit.redoArrangement();
          await flushHullDragWrites(tester);

          final redo = wire.exchanges.skip(beforeRedo).toList();
          expect(
            redo.map((e) => e.op.target),
            unorderedEquals([repinned, untouched]),
          );
          final conflict = redo.singleWhere((e) => e.op.target == repinned);
          final accepted = redo.singleWhere((e) => e.op.target == untouched);
          expect(conflict.op.kind, ConstellationAnchorOpKind.upsert);
          expect(accepted.op.kind, ConstellationAnchorOpKind.upsert);
          expect(accepted.result.status, ConstellationAnchorOpStatus.ok);
          expect(h.server.anchors[untouched], toRestore);
          expect(cubit.isAnchored(untouched), isTrue);

          final stored = h.server.anchors[repinned];
          expect(
            {
              // The live anchors no longer carried these revisions after
              // Undo. Redo must remember each deletion, not the batch cursor.
              'redo guards by target': {
                for (final e in redo)
                  e.op.target.id: e.op.ifRevision?.toDecimalString(),
              },
              'server result': conflict.result.status,
              'server rejection reason': conflict.result.reason,
              'other device’s saved position': (stored?.xUnits, stored?.yUnits),
              'other device’s pin visible locally': cubit.isAnchored(repinned),
            },
            {
              'redo guards by target': deletionRevisions,
              'server result': ConstellationAnchorOpStatus.rejected,
              'server rejection reason': 'conflict',
              'other device’s saved position': (newer.xUnits, newer.yUnits),
              'other device’s pin visible locally': false,
            },
          );
        },
        arranging: true,
        keepWireOpen: true,
        initiallyUnpinned: const {'ann', 'cid'},
        anchorResponse: wire.respond,
      );
    },
  );

  group('large group history with a concurrent move', () {
    for (final redo in [false, true]) {
      final action = redo ? 'Redo' : 'Undo';
      final inverse = redo ? 'Undo' : 'Redo';
      testWidgets(
        '$action finishes the unaffected moves and keeps $inverse available',
        (tester) async {
          final concurrent = ConstellationAnchorTarget.person('ann');
          final initial = {
            concurrent: arrangePosition(-0.6, 0.4),
            for (var i = 1; i <= 400; i++)
              ConstellationAnchorTarget.person('peer-$i'): arrangePosition(
                (i % 20 - 10) / 2,
                (i ~/ 20 - 10) / 2,
              ),
          };
          final moved = {
            for (final MapEntry(key: target, value: position)
                in initial.entries)
              target: arrangePosition(
                position.xUnits + 0.5,
                position.yUnits + 0.25,
              ),
          };
          final wire = _PlacementWire();
          await withHullDragField(
            tester,
            (h) async {
              IconButton command(String name) => tester.widget<IconButton>(
                find.byKey(
                  Key('constellation.arranging.${name.toLowerCase()}'),
                ),
              );
              Future<bool> replay(String name) => name == 'Redo'
                  ? h.cubit.redoArrangement()
                  : h.cubit.undoArrangement();
              final undoButton = command('Undo');
              final redoButton = command('Redo');
              expect(undoButton.tooltip, 'Отменить');
              expect(redoButton.tooltip, 'Повторить');
              expect(undoButton.onPressed, isNull);
              expect(redoButton.onPressed, isNull);
              expect(h.cubit.isAnchored(concurrent), isTrue);

              // Submit one group drop through the same placement API the
              // gesture uses, without depending on which 401 nodes fit onscreen.
              h.placement.place(
                parent: concurrent,
                position: moved[concurrent]!,
                companions: [
                  for (final target in initial.keys.skip(1))
                    (target: target, position: moved[target]!),
                ],
                saveManualHistory: false,
              );
              await h.placement.flushPendingPlacements();
              await flushHullDragWrites(tester);
              expect(h.server.anchors, moved);
              final moveBatches = h.sent
                  .where((r) => r.operationName == 'ConstellationAnchorsApply')
                  .map((r) => r.variables['ops']! as List);
              expect(moveBatches.map((ops) => ops.length), [400, 1]);
              expect(command('Undo').onPressed, isNotNull);
              if (redo) {
                expect(await h.cubit.undoArrangement(), isTrue);
                await flushHullDragWrites(tester);
                expect(h.server.anchors, initial);
              }
              expect(command(action).onPressed, isNotNull);

              // No refresh or realtime hint: the history read still sees the
              // original revision, so the first replay batch hits a conflict.
              final newer = arrangePosition(-2, -3);
              await wire.commit(h.server, [
                ConstellationAnchorApplyOp(
                  clientOpId: 'other-device-move',
                  kind: ConstellationAnchorOpKind.upsert,
                  target: concurrent,
                  position: newer,
                ),
              ]);
              final beforeReplay = wire.exchanges.length;
              await replay(action);
              await flushHullDragWrites(tester);

              final firstBatch = wire.exchanges.skip(beforeReplay).take(400);
              final conflict = firstBatch.singleWhere(
                (e) => e.op.target == concurrent,
              );
              expect(
                conflict.result.status,
                ConstellationAnchorOpStatus.rejected,
              );
              expect(conflict.result.reason, 'conflict');
              expect(h.server.anchors[concurrent], newer);
              expect(tester.takeException(), isNull);

              final expected = redo ? moved : initial;
              final unaffectedAtDestination = initial.keys.where(
                (target) =>
                    target != concurrent &&
                    h.server.anchors[target] == expected[target],
              );
              expect(
                (
                  unaffectedAtDestination: unaffectedAtDestination.length,
                  inverseAvailable: command(inverse).onPressed != null,
                ),
                (unaffectedAtDestination: 400, inverseAvailable: true),
                reason:
                    '$action must finish beyond the conflicting batch '
                    'and keep a way to reverse the moves that succeeded',
              );

              await replay(inverse);
              await flushHullDragWrites(tester);
              expect(
                h.server.anchors,
                {...(redo ? initial : moved), concurrent: newer},
                reason:
                    '$inverse reverses the successful moves without '
                    'overwriting the other device’s placement',
              );
              expect(tester.takeException(), isNull);
            },
            arranging: true,
            keepWireOpen: true,
            initialAnchors: initial,
            anchorResponse: wire.respond,
          );
        },
      );
    }
  });
}

/// The Field's apply contract: a conditional write compares against the last
/// target revision even after a delete; unconditional writes can replace pins.
final class _PlacementWire {
  Map<ConstellationAnchorTarget, ConstellationAnchorRevision>? _revisions;
  final exchanges =
      <({ConstellationAnchorApplyOp op, ConstellationAnchorOpResult result})>[];

  Future<ConstellationAnchorApplyResult> commit(
    ArrangeAnchorRepository server,
    List<ConstellationAnchorApplyOp> ops,
  ) async {
    final before = arrangeRevision(server.revision);
    final revisions = _revisions ??= {
      for (final target in server.anchors.keys) target: before,
    };
    final results = <ConstellationAnchorOpResult>[];
    for (final op in ops) {
      final revision = revisions[op.target] ?? ConstellationAnchorRevision.zero;
      if (op.ifRevision != null && op.ifRevision != revision) {
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            target: op.target,
            status: ConstellationAnchorOpStatus.rejected,
            reason: 'conflict',
          ),
        );
      } else {
        final applied = await server.apply(
          ops: [op],
          params: ConstellationFieldMembershipFilters.defaults,
        );
        final result = applied.results.single;
        results.add(result);
        revisions[op.target] = result.resultingTargetRevision!;
      }
    }
    return ConstellationAnchorApplyResult(
      beforeRevision: before,
      afterRevision: arrangeRevision(server.revision),
      results: results,
    );
  }

  Future<Map<String, dynamic>> respond(
    WireSent request,
    ArrangeAnchorRepository server,
  ) async {
    final inputs = (request.variables['ops']! as List)
        .cast<Map<String, dynamic>>();
    final ops = [
      for (final op in inputs)
        ConstellationAnchorApplyOp(
          clientOpId: op['clientOpId'] as String,
          kind: op['kind'] == 'DELETE'
              ? ConstellationAnchorOpKind.delete
              : ConstellationAnchorOpKind.upsert,
          target: ConstellationAnchorTarget.person(op['targetId'] as String),
          position: switch (op['position']) {
            final Map<String, dynamic> p => arrangePosition(
              (p['xUnits'] as num).toDouble(),
              (p['yUnits'] as num).toDouble(),
            ),
            _ => null,
          },
          ifRevision: switch (op['ifRevision']) {
            final String revision => ConstellationAnchorRevision(
              BigInt.parse(revision),
            ),
            _ => null,
          },
        ),
    ];
    final result = await commit(server, ops);
    final resultsById = {
      for (final item in result.results) item.clientOpId: item,
    };
    exchanges.addAll([
      for (final op in ops) (op: op, result: resultsById[op.clientOpId]!),
    ]);
    return {
      '__typename': 'mutation_root',
      'constellationAnchorsApply': {
        '__typename': 'v2_ConstellationAnchorsApplyResult',
        'beforeRevision': result.beforeRevision.toDecimalString(),
        'afterRevision': result.afterRevision.toDecimalString(),
        'results': [
          for (final op in result.results)
            {
              '__typename': 'v2_ConstellationAnchorOpResult',
              'clientOpId': op.clientOpId,
              'status': op.status == ConstellationAnchorOpStatus.ok
                  ? 'OK'
                  : 'REJECTED',
              'reason': op.reason,
              'resultingTargetRevision': op.resultingTargetRevision
                  ?.toDecimalString(),
              'replayed': false,
              'anchor': switch (op.anchor) {
                final a? => {
                  '__typename': 'v2_ConstellationAnchor',
                  'targetKind': 'PERSON',
                  'targetId': a.target.id,
                  'xUnits': a.position.xUnits,
                  'yUnits': a.position.yUnits,
                  'coordinateSpaceVersion': a.position.coordinateSpaceVersion,
                  'revision': a.revision.toDecimalString(),
                  'placedAt': a.placedAt.toIso8601String(),
                },
                _ => null,
              },
            },
        ],
      },
    };
  }
}
