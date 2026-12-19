import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/shape_apply_wire.dart';
import 'fixtures/shape_preview.dart';

// The sector shape preview on the real anchor transport: the GraphQL
// ConstellationAnchorsApply response goes through the repository and its
// mapper into the placement case, the Field cubit and the map. A remote move
// during the preview shows on the map without changing the preview, nothing
// reaches the server before Apply, and only accepted moves belong in Undo.

Offset _scene(ConstellationCubit cubit, String personId) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    'fp:$personId',
  );
  expect(point, isNotNull, reason: '$personId is on the Field');
  return Offset(point!.x, point.y);
}

Offset _anchorScene(ConstellationAnchorPosition position) =>
    constellationV1AnchorToPoint(position).offset;

void main() {
  testWidgets('a remote move during the preview arrives over the wire and '
      'shows on the map, the preview keeps the destinations it opened with, '
      'and nothing is sent to the server', (tester) async {
    final (:server, :h, :selection) = await openShapePreview(tester);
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
    final lines = paintedShapeLines(tester);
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
    final (:server, :h, :selection) = await openShapePreview(tester);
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

  group('Shape Apply', _shapeApply);

  // Row, Grid and Circle go through the same validated placement path as
  // the sector: Apply sends exactly the previewed targets, the server's
  // acknowledged anchors are those targets, including after a fresh load.
  // Read the editor's paint, not the function computing a formation.
  for (final formation in ['row', 'grid', 'circle']) {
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
      return paintedShapeTargets(tester, h.cubit, _pair);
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
      final (:server, :h, :selection) = await openShapePreview(tester);
      final sectorTargets = paintedShapeTargets(tester, h.cubit, _pair);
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
      final (:server, :h, :selection) = await openShapePreview(tester);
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
  }
}

final _pair = [arrangePersonOne, arrangePersonTwo];

void _shapeApply() {
  for (final explicit in [false, true]) {
    testWidgets(
      explicit
          ? 'an explicitly selected Request has its own edge ghost and one write'
          : 'the clamped person and unselected pinned Request are both previewed before writing',
      (tester) async {
        final field = LayoutHistoryServer();
        final request = pinShapeRequest(field, 2);
        final selected = [..._pair, if (explicit) request];
        final (:server, :h, :selection) = await openShapePreview(
          tester,
          field: field,
          selected: selected,
        );
        final delta =
            drawnNode(h.cubit, request) - drawnNode(h.cubit, arrangePersonTwo);
        aimShapeLeft(selection);
        await tester.pumpAndSettle();
        final count = paintedShapeLines(tester).length;
        final painted = paintedShapeTargets(tester, h.cubit, [
          ..._pair,
          request,
        ]);
        final derived = painted[arrangePersonTwo]! + delta;
        expect(server.mutationRequests, isEmpty);
        await applyShape(tester);
        expect(count, 3);
        if (explicit) {
          expect(painted[request]!.dx, closeTo(shapeLeftEdge, 1e-7));
          expect((derived - painted[request]!).distance, greaterThan(1));
        } else {
          expect((derived - painted[request]!).distance, lessThan(1e-7));
        }
        expect(painted[arrangePersonOne]!.dx, closeTo(shapeLeftEdge, 1e-7));
        expectShapeOps(server, painted);
      },
    );
  }

  for (final change in [
    'revision',
    'proposal',
    'account',
    'closed Field',
  ]) {
    final session = change == 'account' || change == 'closed Field';
    for (final language in session ? ['en'] : ['en', 'ru']) {
      testWidgets(
        '$language: $change during preparation cancels all writes and leaves history unchanged',
        (tester) async {
          final field = LayoutHistoryServer();
          field.seed(
            kind: 1,
            createdAt: DateTime.utc(2026, 8),
            at: field.anchors,
          );
          final (:server, :h, :selection) = await openShapePreview(
            tester,
            field: field,
            language: language,
          );
          Future<List<String>> listed() async => (await tester.runAsync(
            h.repository.listLayoutSnapshots,
          ))!.map((s) => s.id).toList();
          final error = RegExp(
            language == 'ru'
                ? 'не удалось|ошибк|изменил|изменён|попробуйте|не получилось|не сохран|повторите|устарел'
                : 'could not|couldn.t|failed|error|changed|try again|not saved|unable|out of date',
            caseSensitive: false,
          );
          expect(find.textContaining(error), findsNothing);
          final before = await listed();
          expect(before, hasLength(1));
          final canUndo = h.cubit.canUndoArrangement;
          final draft = selection.state.sector!;
          final gate = server.snapshotGate = shapeResponseGate();
          await applyShape(tester);
          expect(server.mutationRequests, ['ConstellationLayoutSnapshotSave']);
          expect(server.batches, isEmpty);
          switch (change) {
            case 'revision':
              server.moveRemotely(arrangePersonTwo, arrangePosition(2, 1));
              await tester.runAsync(h.cubit.load);
              expect(
                h.cubit.state.confirmedProjection!.revision,
                arrangeRevision(server.revision),
              );
            case 'proposal':
              // A new draft can replace one dismissed while saving. The old
              // acknowledgement must not apply or dismiss the replacement.
              if (selection.state.sector == null) selection.beginSector(draft);
              selection.aimSector(direction: draft.direction + 0.6);
              expect(selection.state.sector?.direction, draft.direction + 0.6);
            case 'account':
              h.fixture.account.add('another-viewer');
              await tester.runAsync(h.fixture.ready);
            case 'closed Field':
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.runAsync(h.cubit.close);
          }
          gate.complete();
          await pumpShapeWire(tester);
          final after = await listed();
          expect(server.batches, isEmpty, reason: change);
          expect(h.cubit.canUndoArrangement, canUndo);
          if (!session) {
            expect(
              selection.state.sector,
              isNotNull,
              reason: 'the user can correct or retry the preview',
            );
            if (change == 'proposal') {
              expect(selection.state.sector!.direction, draft.direction + 0.6);
            }
            expect(
              find.textContaining(error),
              findsWidgets,
              reason: 'the preview explains the failed Apply in $language',
            );
          }
          expect(
            after,
            before,
            reason: 'no listed snapshot for an abandoned command',
          );
        },
      );
    }
  }

  for (final shape in ['sector', 'row', 'grid', 'circle']) {
    for (final refusal in ['conflict', 'reset']) {
      for (final action in ['Retry', 'Discard my move', 'Undo']) {
        testWidgets(
          '$shape: $refusal keeps the accepted move and offers $action for the partial result',
          (tester) async {
            final (:server, :h, :selection) = await openShapePreview(tester);
            if (shape != 'sector') {
              final chip = find.byKey(
                Key('constellation.selection.formation.$shape'),
              );
              await tester.ensureVisible(chip);
              await tester.pumpAndSettle();
              await tester.tap(chip);
              await tester.pumpAndSettle();
            }
            expect(selection.state.sector, isNotNull);
            final ghosts = paintedShapeTargets(tester, h.cubit, _pair);
            final oneBefore = _scene(h.cubit, 'p1');
            final remote = arrangePosition(2, -1);
            expect(h.cubit.canUndoArrangement, isFalse);
            server.onApply = () {
              server
                ..onApply = null
                ..moveRemotely(arrangePersonTwo, remote)
                ..refusals[arrangePersonTwo] = refusal;
            };
            await applyShape(tester);
            Future<void> reload() async {
              await tester.runAsync(h.cubit.load);
              await tester.pumpAndSettle();
            }

            await reload();
            expect(
              server.batches.first.map((op) => op['targetId']),
              unorderedEquals(['p1', 'p2']),
            );
            final rejected = server.batches.first.singleWhere(
              (op) => op['targetId'] == 'p2',
            );
            void check(Offset one, Offset two) {
              expect(
                (_scene(h.cubit, 'p2') - two).distance,
                lessThan(1),
                reason: 'p2 should be at $two',
              );
              expect(
                (_scene(h.cubit, 'p1') - one).distance,
                lessThan(1),
                reason: 'p1 should be at $one',
              );
            }

            check(ghosts[arrangePersonOne]!, _anchorScene(remote));
            expect(server.batches, hasLength(1));
            expect(h.cubit.canUndoArrangement, isTrue);
            if (action == 'Undo') {
              expect(await tester.runAsync(h.cubit.undoArrangement), isTrue);
              await pumpShapeWire(tester);
              await reload();
              check(oneBefore, _anchorScene(remote));
              expect(server.batches, hasLength(2));
              expect(server.batches.last.single['targetId'], 'p1');
              expect(h.cubit.canUndoArrangement, isFalse);
              expect(await tester.runAsync(h.cubit.undoArrangement), isFalse);
              await pumpShapeWire(tester);
              await reload();
              expect(server.batches, hasLength(2));
              check(oneBefore, _anchorScene(remote));
              return;
            }
            final marker = find.byKey(
              const Key('constellation.placement.fp:p2'),
            );
            expect(marker, findsOneWidget);
            expect(
              find.byKey(const Key('constellation.placement.fp:p1')),
              findsNothing,
            );
            await tester.tap(
              find.descendant(
                of: marker,
                matching: find.byIcon(Icons.cloud_off_outlined),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Retry'), findsOneWidget);
            expect(find.text('Discard my move'), findsOneWidget);
            final mutations = server.mutationRequests.length;
            await tester.tap(find.text(action));
            await pumpShapeWire(tester);
            await reload();
            expect(marker, findsNothing);
            if (action == 'Retry') {
              expect(server.batches, hasLength(2));
              final retry = server.batches.last.single;
              expect(retry['targetId'], 'p2');
              expect(retry['clientOpId'], isNot(rejected['clientOpId']));
              expectShapePosition(retry, ghosts[arrangePersonTwo]!);
              check(ghosts[arrangePersonOne]!, ghosts[arrangePersonTwo]!);
            } else {
              expect(server.mutationRequests, hasLength(mutations));
              expect(server.batches, hasLength(1));
              check(ghosts[arrangePersonOne]!, _anchorScene(remote));
            }
          },
        );
      }
    }
  }
}
