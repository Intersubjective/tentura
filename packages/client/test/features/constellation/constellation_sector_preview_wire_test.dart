import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

// The sector shape preview on the real anchor transport: the GraphQL
// ConstellationAnchorsApply response goes through the repository and its
// mapper into the placement case, the Field cubit and the map. A remote move
// during the preview shows on the map without changing the preview, nothing
// reaches the server before Apply, and an Apply the server partly refuses
// leaves no half-applied group and no Undo entry.

Offset _scene(ConstellationCubit cubit, String personId) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    'fp:$personId',
  );
  expect(point, isNotNull, reason: '$personId is on the Field');
  return Offset(point!.x, point.y);
}

Offset _anchorScene(ConstellationAnchorPosition position) =>
    constellationV1AnchorToPoint(position).offset;

typedef _Wire = ({
  LayoutHistoryServer server,
  LayoutHistoryHarness h,
  ConstellationSelectionCubit selection,
});

/// The Field over the wire, with p1 and p2 selected in Arranging and the
/// sector preview opened from the bar.
Future<_Wire> _openPreview(WidgetTester tester) async {
  final server = LayoutHistoryServer();
  final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
  await pumpConstellationBody(
    tester,
    h.cubit,
    size: const Size(1200, 900),
    locale: const Locale('en'),
  );
  await tester.pumpAndSettle();
  final selection = tester.constellationSelectionUnderTest();
  enterConstellationArrangingForTests(selection);
  selection.addAll([arrangePersonOne, arrangePersonTwo]);
  await tester.pumpAndSettle();
  final arrange = find.byKey(const Key('constellation.selection.arrange'));
  await tester.ensureVisible(arrange);
  await tester.pumpAndSettle();
  await tester.tap(arrange);
  await tester.pumpAndSettle();
  expect(selection.state.sector, isNotNull, reason: 'the preview is open');
  return (server: server, h: h, selection: selection);
}

/// Every line the preview paints, as (from, to) in its own coordinates:
/// each ghost is joined to the node it stands for.
List<(Offset, Offset)> _paintedLines(WidgetTester tester) {
  final shape = tester.renderObject<RenderCustomPaint>(
    find.byKey(const Key('constellation.sector.shape')),
  );
  final canvas = TestRecordingCanvas();
  shape.paint(TestRecordingPaintingContext(canvas), Offset.zero);
  return [
    for (final call in canvas.invocations)
      if (call.invocation.memberName == #drawLine)
        (
          call.invocation.positionalArguments[0] as Offset,
          call.invocation.positionalArguments[1] as Offset,
        ),
  ];
}

void main() {
  testWidgets('a remote move during the preview arrives over the wire and '
      'shows on the map, the preview keeps the destinations it opened with, '
      'and nothing is sent to the server', (tester) async {
    final (:server, :h, :selection) = await _openPreview(tester);
    final draft = selection.state.sector!;
    final context = tester.element(find.byType(ConstellationBody));
    final items = constellationSectorItems(h.cubit, selection.state);
    final spacing = constellationSectorSpacing(
      context,
      h.cubit,
      items.targets.values,
    );
    final layout = constellationSectorPreview(
      selection: selection.state,
      items: items,
      minSpacing: spacing,
    )!;
    final atStart = {
      for (final MapEntry(key: graphId, value: point) in layout.targets.entries)
        items.targets[graphId]!: point.offset,
    };
    final oneStart = _scene(h.cubit, 'p1');
    final twoStart = _scene(h.cubit, 'p2');
    final twoId = items.targets.entries
        .firstWhere((entry) => entry.value == arrangePersonTwo)
        .key;

    // A place for p2 that changes where a fresh arrangement would put it.
    final reach = (oneStart - draft.centre.offset).distance;
    final oneAngle = math.atan2(
      oneStart.dy - draft.centre.y,
      oneStart.dx - draft.centre.x,
    );
    ConstellationAnchorPosition? remote;
    for (final side in [0.6, -0.6, 1.2, -1.2]) {
      final angle = oneAngle + side;
      final candidate =
          draft.centre.offset +
          Offset(math.cos(angle), math.sin(angle)) * reach;
      final fresh = arrangeConstellationSector(
        centre: draft.centre,
        members: [
          for (final member in items.members)
            if (member.id == twoId)
              (id: member.id, position: candidate.lPoint)
            else
              member,
        ],
        direction: draft.direction,
        span: draft.span,
        innerRadius: draft.radius,
        outerRadius: draft.outerRadius,
        minSpacing: spacing,
      );
      if ((fresh.targets[twoId]!.offset - atStart[arrangePersonTwo]!).distance >
          1) {
        remote = constellationPointToV1Anchor(candidate.lPoint);
        break;
      }
    }
    expect(remote, isNotNull, reason: 'the test needs a telling move');

    server.moveRemotely(arrangePersonTwo, remote!);
    await tester.runAsync(
      h.cubit.load,
    );
    await tester.pumpAndSettle();

    final twoNow = _scene(h.cubit, 'p2');
    expect(
      (twoNow - _anchorScene(remote)).distance,
      lessThan(2),
      reason: 'the remote move of p2 is shown, not lost',
    );
    expect(selection.state.sector, draft, reason: 'the draft stays');
    final lines = _paintedLines(tester);
    Offset local(Offset scene) =>
        h.cubit.graphController.sceneToViewportLocal(scene);
    for (final (target, from) in [
      (arrangePersonOne, [oneStart]),
      (arrangePersonTwo, [twoStart, twoNow]),
    ]) {
      final to = local(atStart[target]!);
      expect(
        lines.any(
          (line) =>
              (line.$2 - to).distance < 1 &&
              from.any((f) => (line.$1 - local(f)).distance < 1),
        ),
        isTrue,
        reason: '${target.id} keeps its ghost at $to; painted $lines',
      );
    }
    expect(server.mutationRequests, isEmpty, reason: 'nothing sent');
  });

  testWidgets('adjusting the preview with Size, rotation, span and centre '
      'moves sends nothing over the wire', (tester) async {
    final (:server, :h, :selection) = await _openPreview(tester);
    final start = selection.state.sector!;
    for (final key in const [
      Key('constellation.selection.size_up'),
      Key('constellation.selection.rotate_right'),
      Key('constellation.selection.move_right'),
      Key('constellation.selection.size_down'),
    ]) {
      final control = find.byKey(key);
      expect(control, findsOneWidget, reason: '$key is on the bar');
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    await tester.drag(
      find.byKey(const Key('constellation.selection.width')),
      const Offset(40, 0),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(selection.state.sector, isNot(start), reason: 'it was adjusted');
    expect(server.mutationRequests, isEmpty, reason: 'nothing sent');
    expect(server.batches, isEmpty);
  });

  // The server answers per op, as the real one does: it keeps p1's
  // accepted write and refuses p2's, because another device moved p2 while
  // this Apply was on its way. All or nothing is the client's job; the
  // assertions are on what the user sees after a fresh read.
  for (final reason in ['conflict', 'reset']) {
    testWidgets('Apply answered with $reason for one target over the wire '
        'leaves no half-applied group, keeps the remote move and adds no '
        'Undo entry', (tester) async {
      final (:server, :h, :selection) = await _openPreview(tester);
      final oneBefore = _scene(h.cubit, 'p1');
      final remote = arrangePosition(5, -5);
      expect(h.cubit.canUndoArrangement, isFalse, reason: 'fresh start');
      server.onApply = () {
        server
          ..moveRemotely(arrangePersonTwo, remote)
          ..refusals[arrangePersonTwo] = reason;
      };

      final apply = find.byKey(
        const Key('constellation.selection.sector_apply'),
      );
      await tester.ensureVisible(apply);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }
      await tester.runAsync(
        h.cubit.load,
      );
      await tester.pumpAndSettle();

      expect(server.batches, isNotEmpty, reason: 'Apply was sent');
      expect(
        server.batches.first.map((op) => op['targetId']),
        containsAll(['p1', 'p2']),
        reason: 'one batch for the group',
      );
      expect(
        (_scene(h.cubit, 'p1') - oneBefore).distance,
        lessThan(1),
        reason: 'no half-applied group: p1 is drawn where it was',
      );
      expect(
        (_scene(h.cubit, 'p2') - _anchorScene(remote)).distance,
        lessThan(1),
        reason: 'the remote move of p2 is shown, not overwritten',
      );
      expect(
        h.cubit.canUndoArrangement,
        isFalse,
        reason: 'no Undo entry for an arrangement that did not happen',
      );
    });
  }

  // Row, Grid and Circle go through the same validated placement path as
  // the sector: Apply sends exactly the previewed targets, the server's
  // acknowledged anchors are those targets, and a refusal keeps the
  // all-or-nothing behaviour. The previewed targets are read from what the
  // editor paints (each ghost joined to its node), so the test does not
  // depend on which function computes a formation.
  for (final formation in ['row', 'grid', 'circle']) {
    /// The ghost place the preview paints for each selected node, in scene
    /// coordinates.
    Map<ConstellationAnchorTarget, Offset> paintedTargets(
      WidgetTester tester,
      LayoutHistoryHarness h,
    ) {
      final lines = _paintedLines(tester);
      final controller = h.cubit.graphController;
      return {
        for (final target in [arrangePersonOne, arrangePersonTwo])
          target: () {
            final from = controller.sceneToViewportLocal(
              _scene(h.cubit, target.id),
            );
            final joined = lines.where((line) => (line.$1 - from).distance < 1);
            expect(
              joined,
              hasLength(1),
              reason: '${target.id} has one ghost; painted $lines',
            );
            return controller.viewportLocalToScene(joined.single.$2);
          }(),
      };
    }

    Future<Map<ConstellationAnchorTarget, Offset>> pickFormation(
      WidgetTester tester,
      LayoutHistoryHarness h,
      ConstellationSelectionCubit selection,
    ) async {
      final chip = find.byKey(
        Key('constellation.selection.formation.$formation'),
      );
      expect(chip, findsOneWidget, reason: '$formation is offered');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(selection.state.sector, isNotNull, reason: 'still previewing');
      return paintedTargets(tester, h);
    }

    Future<void> applyOverTheWire(
      WidgetTester tester,
      LayoutHistoryHarness h,
    ) async {
      final apply = find.byKey(
        const Key('constellation.selection.sector_apply'),
      );
      await tester.ensureVisible(apply);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }
      await tester.runAsync(h.cubit.load);
      await tester.pumpAndSettle();
    }

    testWidgets('$formation: Apply sends the previewed targets over the wire '
        'and the acknowledged anchors are exactly those targets', (
      tester,
    ) async {
      final (:server, :h, :selection) = await _openPreview(tester);
      final sectorTargets = paintedTargets(tester, h);
      final previewed = await pickFormation(tester, h, selection);
      expect(
        previewed.values.every(
          (p) => sectorTargets.values.every((q) => (p - q).distance > 1),
        ),
        isTrue,
        reason: '$formation places differ from the sector places',
      );
      expect(
        (previewed[arrangePersonOne]! - previewed[arrangePersonTwo]!).distance,
        closeTo(selection.state.sector!.inputs.minSpacing, 1),
        reason: 'two $formation places are one footprint apart',
      );
      expect(server.mutationRequests, isEmpty, reason: 'nothing sent yet');

      await applyOverTheWire(tester, h);

      expect(server.batches, hasLength(1), reason: 'one batch for the group');
      expect(
        server.batches.single.map((op) => op['targetId']),
        unorderedEquals(['p1', 'p2']),
      );
      for (final MapEntry(key: target, value: point) in previewed.entries) {
        final stored = server.anchors[target];
        expect(stored, isNotNull, reason: '${target.id} was acknowledged');
        expect(
          (_anchorScene(stored!) - point).distance,
          lessThan(1),
          reason: '${target.id} is stored where the preview showed',
        );
        expect(
          (_scene(h.cubit, target.id) - point).distance,
          lessThan(1),
          reason: '${target.id} is drawn where the preview showed',
        );
      }
      expect(selection.state.sector, isNull, reason: 'the editor closes');
    });

    testWidgets('$formation: adjusting the preview with Size, rotation and '
        'centre moves sends nothing over the wire', (tester) async {
      final (:server, :h, :selection) = await _openPreview(tester);
      await pickFormation(tester, h, selection);
      final start = selection.state.sector;
      for (final key in const [
        Key('constellation.selection.size_up'),
        Key('constellation.selection.rotate_right'),
        Key('constellation.selection.move_right'),
        Key('constellation.selection.size_down'),
      ]) {
        final control = find.byKey(key);
        expect(control, findsOneWidget, reason: '$key is on the bar');
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(selection.state.sector, isNot(start), reason: 'it was adjusted');
      expect(server.mutationRequests, isEmpty, reason: 'nothing sent');
      expect(server.batches, isEmpty);
    });

    // Mirrors the sector: another device moves p2 while Apply is on its
    // way and the server refuses p2's op with [reason].
    for (final reason in ['conflict', 'reset']) {
      testWidgets('$formation: Apply answered with $reason for one target '
          'over the wire leaves no half-applied group, keeps the remote move '
          'and adds no Undo entry', (tester) async {
        final (:server, :h, :selection) = await _openPreview(tester);
        final oneBefore = _scene(h.cubit, 'p1');
        await pickFormation(tester, h, selection);
        final remote = arrangePosition(5, -5);
        expect(h.cubit.canUndoArrangement, isFalse, reason: 'fresh start');
        server.onApply = () {
          server
            ..moveRemotely(arrangePersonTwo, remote)
            ..refusals[arrangePersonTwo] = reason;
        };

        await applyOverTheWire(tester, h);

        expect(server.batches, isNotEmpty, reason: 'Apply was sent');
        expect(
          server.batches.first.map((op) => op['targetId']),
          containsAll(['p1', 'p2']),
          reason: 'one batch for the group',
        );
        expect(
          (_scene(h.cubit, 'p1') - oneBefore).distance,
          lessThan(1),
          reason: 'no half-applied group: p1 is drawn where it was',
        );
        expect(
          (_scene(h.cubit, 'p2') - _anchorScene(remote)).distance,
          lessThan(1),
          reason: 'the remote move of p2 is shown, not overwritten',
        );
        expect(
          h.cubit.canUndoArrangement,
          isFalse,
          reason: 'no Undo entry for an arrangement that did not happen',
        );
      });
    }
  }
}
