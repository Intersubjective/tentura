import 'package:flutter/widgets.dart';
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
