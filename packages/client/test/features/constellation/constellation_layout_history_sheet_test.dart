import 'dart:convert';
import 'dart:io';

import 'fixtures/field_layout_recovery_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';

Map<String, Offset?> _positions(ConstellationCubit cubit) => {
  for (final id in ['p1', 'p2', 'p3', 'p4'])
    id: cubit.graphController.getPositionOrNullForId('fp:$id'),
};

/// The sheet promises painted, tappable thumbnails. Select them in their
/// visible order without prescribing row keys, row widget classes or date copy.
Finder _thumbnails() => find.byElementPredicate(
  (element) {
    final widget = element.widget;
    return widget is CustomPaint &&
        element.findAncestorWidgetOfExactType<ConstellationLayoutThumbnail>() !=
            null &&
        (widget.painter != null || widget.foregroundPainter != null) &&
        ModalRoute.of(element)?.isCurrent == true;
  },
);

Finder _thumbnailAt(WidgetTester tester, int index) {
  final elements = _thumbnails().evaluate().toList()
    ..sort((a, b) {
      final at = tester.getTopLeft(
        find.byElementPredicate((e) => identical(e, a)),
      );
      final bt = tester.getTopLeft(
        find.byElementPredicate((e) => identical(e, b)),
      );
      final vertical = at.dy.compareTo(bt.dy);
      return vertical != 0 ? vertical : at.dx.compareTo(bt.dx);
    });
  expect(elements.length, greaterThan(index));
  return find.byElementPredicate((e) => identical(e, elements[index]));
}

Finder _thumbnailFor(
  WidgetTester tester,
  LayoutHistoryServer server,
  LayoutHistorySnapshot snapshot,
) {
  final ordered = [...server.snapshots]
    ..sort((a, b) {
      final kind = a.kind.compareTo(b.kind);
      return kind != 0 ? kind : b.createdAt.compareTo(a.createdAt);
    });
  expect(_thumbnails(), findsNWidgets(ordered.length));
  return _thumbnailAt(tester, ordered.indexOf(snapshot));
}

/// Widget actions can leave a refresh in the fake-async zone. Keep pumping
/// while awaiting a subsequent action that may share that in-flight refresh.
Future<T?> _runWithPumps<T>(
  WidgetTester tester,
  Future<T> Function() action,
) => tester.runAsync(() async {
  var completed = false;
  final result = action().whenComplete(() => completed = true);
  for (var i = 0; i < 100 && !completed; i++) {
    await tester.pumpAndSettle();
    await Future<void>.delayed(Duration.zero);
  }
  expect(
    completed,
    isTrue,
    reason: 'the action completes while frames are pumped',
  );
  return result;
});

Future<void> _tap(WidgetTester tester, String label) async {
  final action = find.text(label);
  expect(
    action,
    findsOneWidget,
    reason: 'the visible $label action is reachable',
  );
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _arrange(WidgetTester tester, String action) async {
  enterConstellationArrangingForTests(
    tester
        .element(find.byType(ConstellationBody))
        .read<ConstellationSelectionCubit>(),
  );
  await tester.pumpAndSettle();
  await tapConstellationArrangeOverflowAction(tester, action);
}

/// Keep the actual Field, camera controls and selection bar mounted so layout
/// changes, including preview and Tidy offsets, reach the rendered positions.
Future<ConstellationSelectionCubit> _mount(
  WidgetTester tester,
  LayoutHistoryHarness h, {
  Locale locale = const Locale('en'),
}) async {
  final selection = constellationSelectionForFieldBodyTests();
  addTearDown(selection.close);
  await pumpArrangeBody(
    tester,
    h.cubit,
    arrangeV2Enabled: true,
    selection: selection,
    locale: locale,
  );
  await tester.pumpAndSettle();
  return selection;
}

/// A prior layout from a different session: free people overlap and are far
/// from their canonical directions. Pinned people retain their real positions.
class _OverlappingFreePeople implements SceneLayoutAlgorithm {
  _OverlappingFreePeople(this.before);
  final Map<String, Offset?> before;

  @override
  Stream<GraphLayoutFrame> layout(GraphLayoutRequest request) async* {
    final ego = Offset(
      request.canvasSize.width / 2,
      request.canvasSize.height / 2,
    );
    yield GraphLayoutFrame(
      ticket: request.ticket,
      sequence: 0,
      isTerminal: true,
      positions: {
        for (final id in request.nodeIds)
          id: switch (id) {
            'fp:p3' => ScenePoint(x: ego.dx - 10, y: ego.dy - 340),
            'fp:p4' => ScenePoint(x: ego.dx + 10, y: ego.dy - 340),
            _ => ScenePoint(
              x: before[id.replaceFirst('fp:', '')]?.dx ?? ego.dx,
              y: before[id.replaceFirst('fp:', '')]?.dy ?? ego.dy,
            ),
          },
      },
    );
  }
}

void _expectSamePositions(
  Map<String, Offset?> actual,
  Map<String, Offset?> expected,
) {
  expect(actual.keys, unorderedEquals(expected.keys));
  for (final id in expected.keys) {
    expect(actual[id], isNotNull, reason: '$id remains on the Field');
    expect(expected[id], isNotNull, reason: '$id has a reference position');
    expect(actual[id]!.dx, closeTo(expected[id]!.dx, 0.01), reason: '$id x');
    expect(actual[id]!.dy, closeTo(expected[id]!.dy, 0.01), reason: '$id y');
  }
}

/// The modal confirmation shown over the Field, located by its buttons in the
/// current popup route without binding the tests to its title or the confirm
/// label: Cancel is the shared Cancel copy, confirm is the other button.
({Finder cancel, Finder confirm})? _confirmation(WidgetTester tester) {
  final buttons = find
      .byWidgetPredicate((w) => w is ButtonStyleButton)
      .evaluate()
      .where((e) {
        final route = ModalRoute.of(e);
        return route is PopupRoute && route.isCurrent;
      })
      .toList();
  if (buttons.isEmpty) return null;
  final cancelCopy = fieldLayoutCopy(tester).buttonCancel;
  bool isCancel(Element button) => find
      .descendant(
        of: find.byElementPredicate((e) => identical(e, button)),
        matching: find.text(cancelCopy),
      )
      .evaluate()
      .isNotEmpty;
  final cancel = buttons.where(isCancel).toList();
  final confirm = buttons.where((b) => !isCancel(b)).toList();
  expect(cancel, hasLength(1), reason: 'the confirmation offers Cancel');
  expect(confirm, hasLength(1), reason: 'the confirmation offers one confirm');
  return (
    cancel: find.byElementPredicate((e) => identical(e, cancel.single)),
    confirm: find.byElementPredicate((e) => identical(e, confirm.single)),
  );
}

Future<void> _answerConfirmation(
  WidgetTester tester, {
  required bool confirm,
}) async {
  final dialog = _confirmation(tester);
  expect(dialog, isNotNull, reason: 'a replace confirmation is open');
  await tapLayoutControl(tester, confirm ? dialog!.confirm : dialog!.cancel);
  await tester.pumpAndSettle();
}

/// The snapshot ids the favourite restores were sent with, in order.
List<Object?> _favouriteRestoreIds(LayoutHistoryServer server) => [
  for (final op in server.operationVariables)
    if (op.name == 'ConstellationLayoutFavouriteRestore')
      op.variables['snapshotId'],
];

/// The shipped copy of [key] in [locale], read from the ARB source so the
/// tests bind to the strings the Field must show, not to any new text.
String _arbCopy(Locale locale, String key) {
  final arb =
      jsonDecode(
            File('l10n/app_${locale.languageCode}.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final value = arb[key];
  expect(
    value,
    isA<String>().having((v) => v.trim(), 'text', isNotEmpty),
    reason: '$key exists in app_${locale.languageCode}.arb',
  );
  return value! as String;
}

/// Whether [text] is visible, as a whole string or inside a longer message.
bool _shows(Set<String> texts, String text) =>
    texts.any((shown) => shown.contains(text));

int _count(LayoutHistoryServer server, String operation) =>
    server.mutationRequests.where((name) => name == operation).length;

/// Every visible text, to tell which message an action added.
Set<String> _texts(WidgetTester tester) => {
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    ?text.data ?? text.textSpan?.toPlainText(),
};

/// Arranging is entered first, so only the action's own feedback is new.
Future<Set<String>> _arrangeCollectingNewTexts(
  WidgetTester tester,
  String action, {
  bool confirmReplace = false,
}) async {
  enterConstellationArrangingForTests(
    tester
        .element(find.byType(ConstellationBody))
        .read<ConstellationSelectionCubit>(),
  );
  await tester.pumpAndSettle();
  final before = _texts(tester);
  await tapConstellationArrangeOverflowAction(tester, action);
  if (confirmReplace) await _answerConfirmation(tester, confirm: true);
  for (var i = 0; i < 5; i++) {
    await tester.pumpAndSettle();
  }
  return _texts(tester).difference(before);
}

void _expectAnchorsAtPositions(
  Map<ConstellationAnchorTarget, ConstellationAnchorPosition> anchors,
  Map<String, Offset?> positions,
) {
  for (final entry in anchors.entries) {
    final point = constellationV1AnchorToPoint(entry.value);
    final position = positions[entry.key.id]!;
    expect(point.x, closeTo(position.dx, 0.01), reason: '${entry.key.id} x');
    expect(point.y, closeTo(position.dy, 0.01), reason: '${entry.key.id} y');
  }
}

void main() {
  testWidgets(
    'No-selection recovery previews history before Cancel, dismissal or Restore',
    (tester) async {
      final server = LayoutHistoryServer();
      final older = server.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 10, 23),
        at: {arrangePersonTwo: arrangePosition(3, -4)},
      );
      final selected = server.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 10, 24),
        at: {arrangePersonOne: arrangePosition(-5, -2)},
      );
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      final selection = await _mount(tester, h);
      final copy = fieldLayoutCopy(tester);
      final pins = Map.of(server.anchors);
      final before = _positions(h.cubit);
      final restore = find.widgetWithText(
        FilledButton,
        copy.constellationRestoreLayout,
      );
      final sheet = find.byType(ConstellationLayoutHistorySheet);
      final beforeRevision = server.revision;
      void expectNoMutation(String action) {
        expect(server.mutationRequests, isEmpty, reason: action);
        expect(server.snapshotSaves, 0, reason: action);
        expect(server.batches, isEmpty, reason: action);
        expect(server.revision, beforeRevision, reason: action);
      }

      final siblingEntryCounts = <int>[];
      for (final exit in ['button', 'barrier', 'restore']) {
        await openLayoutRecovery(tester);
        siblingEntryCounts.add(automaticLayoutEntry(copy).evaluate().length);
        await tapLayoutControl(
          tester,
          find.text(copy.constellationLayoutHistory),
        );
        expect(sheet, findsOneWidget);
        expect(find.byType(ConstellationLayoutThumbnail), findsNWidgets(2));
        expect(tester.widget<FilledButton>(restore).onPressed, isNull);
        await tapLayoutControl(tester, _thumbnailFor(tester, server, selected));
        expect(tester.widget<FilledButton>(restore).onPressed, isNotNull);
        expect(_positions(h.cubit), isNot(before));
        _expectAnchorsAtPositions(selected.anchors, _positions(h.cubit));
        expectNoMutation('previewing a snapshot');
        expect(server.events, isEmpty);
        expect(h.placement.history.length, 0);
        if (exit == 'barrier') {
          final barrier = find
              .byType(ModalBarrier)
              .hitTestable(at: Alignment.topLeft)
              .last;
          await tester.tapAt(tester.getTopLeft(barrier) + const Offset(8, 8));
          await tester.pumpAndSettle();
        } else {
          await tapLayoutControl(
            tester,
            exit == 'restore' ? restore : find.text(copy.buttonCancel),
          );
        }
        if (exit == 'restore') {
          await tester.runAsync(() async {
            for (var i = 0; i < 80 && sheet.evaluate().isNotEmpty; i++) {
              await tester.pump(const Duration(milliseconds: 50));
              await Future<void>.delayed(Duration.zero);
            }
          });
          await tester.pumpAndSettle();
        }
        expect(sheet, findsNothing, reason: '$exit closes history');
        if (exit != 'restore') {
          _expectSamePositions(_positions(h.cubit), before);
          expect(server.anchors, pins);
          expect(
            server.snapshots.map((s) => s.id),
            unorderedEquals([selected.id, older.id]),
          );
          expectNoMutation('closing history via $exit');
          expect(server.events, isEmpty);
          expect(h.placement.history.length, 0);
        }
      }
      expect(server.snapshotSaves, 1);
      expect(server.mutationRequests, ['ConstellationLayoutSnapshotRestore']);
      expect(server.batches, isEmpty);
      expect(server.events, ['save:1:1', 'restore:${selected.id}']);
      expect(server.anchors, selected.anchors);
      expect(h.placement.history.length, 1);
      expect(selection.state.isEmpty, isTrue);
      expect(selection.state.selecting, isFalse);
      expect(
        siblingEntryCounts,
        everyElement(1),
        reason: 'history stays alongside the automatic layout submenu',
      );
    },
  );

  group('layout history sheet', () {
    for (final (index, description) in [
      (0, 'puts the favourite thumbnail above every history layout'),
      (1, 'puts the newest history thumbnail directly below the favourite'),
      (2, 'puts the oldest history thumbnail last'),
    ]) {
      testWidgets(description, (tester) async {
        final server = LayoutHistoryServer();
        final old = server.seed(
          kind: 1,
          createdAt: DateTime.utc(2026, 10, 23),
          at: {arrangePersonOne: arrangePosition(4, 2)},
        );
        final favourite = server.seed(
          kind: 0,
          createdAt: DateTime.utc(2026, 10, 22),
          at: server.anchors,
        );
        final newest = server.seed(
          kind: 1,
          createdAt: DateTime.utc(2026, 10, 25),
          at: {},
        );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);

        await _arrange(tester, 'Layout history');

        expect(
          _thumbnails(),
          findsNWidgets(3),
          reason: 'every saved layout has a thumbnail, including the empty one',
        );
        expect(
          server.events,
          isEmpty,
          reason: 'opening history writes nothing',
        );
        await tester.tap(_thumbnailAt(tester, index));
        await tester.pumpAndSettle();
        expect(
          server.events,
          isEmpty,
          reason: 'selecting a thumbnail only previews',
        );
        await _tap(tester, 'Restore this');

        final selected = [favourite, newest, old][index];
        expect(server.events, ['save:1:1', 'restore:${selected.id}']);
        expect(
          server.anchors,
          selected.anchors,
          reason:
              'the visible thumbnail selects the layout in the promised order',
        );
      });
    }

    testWidgets(
      'tapping a history layout previews without writes, then '
      'Restore this saves the replaced layout once and is undone in one step',
      (tester) async {
        final server = LayoutHistoryServer();
        final source = server.seed(
          kind: 1,
          createdAt: DateTime.utc(2026, 10, 24),
          at: {
            arrangePersonOne: arrangePosition(-5, -2),
          },
        );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        // Make the committed layout newer than both the saved source and the
        // initial fetch, so a stale pre-restore snapshot is distinguishable.
        h.placement.place(
          parent: arrangePersonOne,
          position: arrangePosition(7, 2),
          companions: const [],
        );
        await tester.pumpAndSettle();
        expect(server.anchors[arrangePersonOne]!.xUnits, closeTo(7, 1e-6));
        // The fake server does not publish realtime invalidations. Refresh
        // explicitly to display the acknowledged layout before previewing it.
        await _runWithPumps(tester, h.cubit.load);
        await tester.pumpAndSettle();
        final before = Map.of(server.anchors);
        final beforePositions = _positions(h.cubit);
        _expectAnchorsAtPositions(before, beforePositions);
        final existingSnapshotIds = server.snapshots.map((s) => s.id).toSet();
        final eventsBeforePreview = List.of(server.events);
        final undoStepsBeforeRestore = h.placement.history.length;
        await _arrange(tester, 'Layout history');

        await tester.tap(_thumbnailFor(tester, server, source));
        await tester.pumpAndSettle();
        final previewPositions = _positions(h.cubit);
        expect(previewPositions, isNot(beforePositions));
        expect(server.events, eventsBeforePreview);
        expect(server.anchors, before);

        final anchorsAtSave =
            <Map<ConstellationAnchorTarget, ConstellationAnchorPosition>>[];
        List<LayoutHistorySnapshot>? snapshotsAtRestore;
        List<String>? eventsAtRestore;
        Map<ConstellationAnchorTarget, ConstellationAnchorPosition>?
        anchorsAtRestore;
        server.onSave = () {
          anchorsAtSave.add(Map.of(server.anchors));
        };
        server.onRestore = (snapshotId) {
          expect(snapshotId, source.id);
          snapshotsAtRestore = server.snapshots
              .where((s) => !existingSnapshotIds.contains(s.id))
              .toList();
          eventsAtRestore = server.events
              .skip(eventsBeforePreview.length)
              .toList();
          anchorsAtRestore = Map.of(server.anchors);
        };

        await _tap(tester, 'Restore this');

        expect(
          anchorsAtSave,
          hasLength(1),
          reason: 'restoring a history layout saves exactly once',
        );
        expect(anchorsAtSave.single, before);
        expect(eventsAtRestore, [
          'save:1:1',
        ], reason: 'the save has completed before the restore mutates anchors');
        expect(anchorsAtRestore, before);
        expect(snapshotsAtRestore, hasLength(1));
        final saved = snapshotsAtRestore!.single;
        expect(saved.kind, 1);
        expect(saved.reason, 1);
        expect(saved.anchors, before);
        // Snapshot anchor coordinates must describe the latest committed
        // positions, rather than the older source or its displayed preview.
        _expectAnchorsAtPositions(saved.anchors, beforePositions);
        expect(server.events.skip(eventsBeforePreview.length), [
          'save:1:1',
          'restore:${source.id}',
        ]);
        expect(
          server.snapshots.where((s) => !existingSnapshotIds.contains(s.id)),
          hasLength(1),
        );
        expect(server.anchors, source.anchors);
        _expectSamePositions(_positions(h.cubit), previewPositions);
        expect(h.placement.history.length, undoStepsBeforeRestore + 1);
        server.onSave = null;
        server.onRestore = null;
        expect(
          await _runWithPumps(tester, h.cubit.undoArrangement),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(server.anchors, before);
        expect(
          h.placement.history.length,
          undoStepsBeforeRestore,
          reason: 'one Undo consumes only the restore step',
        );
      },
    );

    testWidgets('cancelling a layout preview restores every composed position '
        'without changing pins or history', (tester) async {
      final server = LayoutHistoryServer();
      final source = server.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 10, 24),
        at: {arrangePersonOne: arrangePosition(-5, -2)},
      );
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      await _mount(tester, h);
      final before = _positions(h.cubit);
      final pins = Map.of(server.anchors);

      await _arrange(tester, 'Layout history');
      await tester.tap(_thumbnailFor(tester, server, source));
      await tester.pumpAndSettle();
      expect(_positions(h.cubit), isNot(before));
      await _tap(tester, 'Cancel');

      _expectSamePositions(_positions(h.cubit), before);
      expect(server.anchors, pins);
      expect(server.events, isEmpty);
      expect(h.cubit.canUndoArrangement, isFalse);
    });
  });

  group('favourite layout', () {
    testWidgets(
      'Save as favourite replaces the favourite and one Undo restores '
      'the previous favourite without moving the current Field',
      (tester) async {
        final server = LayoutHistoryServer();
        final previous = server.seed(
          kind: 0,
          createdAt: DateTime.utc(2026, 10, 24),
          at: {arrangePersonOne: arrangePosition(-5, -2)},
        );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        final current = Map.of(server.anchors);
        final positions = _positions(h.cubit);

        await _arrange(tester, 'Save as favourite');
        await _answerConfirmation(tester, confirm: true);

        expect(server.favourite!.anchors, current);
        expect(server.snapshots.where((s) => s.kind == 0), hasLength(1));
        expect(h.cubit.canUndoArrangement, isTrue);
        _expectSamePositions(_positions(h.cubit), positions);
        expect(
          await _runWithPumps(tester, h.cubit.undoArrangement),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(server.favourite!.anchors, previous.anchors);
        expect(server.anchors, current);
        _expectSamePositions(_positions(h.cubit), positions);
        expect(
          h.cubit.canUndoArrangement,
          isFalse,
          reason: 'saving a favourite is one undo step',
        );
      },
    );

    testWidgets('Restore favourite writes one pre-restore snapshot and '
        'does not duplicate the snapshot saved by the restore endpoint', (
      tester,
    ) async {
      final server = LayoutHistoryServer();
      final favourite = server.seed(
        kind: 0,
        createdAt: DateTime.utc(2026, 10, 24),
        at: {arrangePersonOne: arrangePosition(-5, -2)},
      );
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      await _mount(tester, h);
      final before = Map.of(server.anchors);

      await _arrange(tester, 'Restore favourite');

      expect(server.events, ['save:1:1', 'restore:${favourite.id}']);
      expect(server.snapshots.where((s) => s.kind == 1), hasLength(1));
      expect(server.snapshots.last.anchors, before);
      expect(server.anchors, favourite.anchors);
      expect(
        await _runWithPumps(tester, h.cubit.undoArrangement),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(server.anchors, before);
    });
  });

  group('layout restoration across devices', () {
    for (final kind in [0, 1]) {
      testWidgets(
        'preview then Restore this for a ${kind == 0 ? 'favourite' : 'history'} '
        'snapshot on a second device clears prior hints and Tidy offsets '
        'and reproduces the first device positions',
        (tester) async {
          final server = LayoutHistoryServer();
          final first = (await tester.runAsync(
            () => layoutHistoryHarness(server),
          ))!;
          await _mount(tester, first);
          if (kind == 0) await _arrange(tester, 'Save as favourite');
          final source = kind == 0
              ? server.favourite!
              : server.seed(
                  kind: 1,
                  createdAt: DateTime.utc(2026, 10, 24),
                  at: server.anchors,
                );
          final expected = _positions(first.cubit);
          expect(expected.values, everyElement(isNotNull));

          final second = (await tester.runAsync(
            () => layoutHistoryHarness(server),
          ))!;
          await _mount(tester, second);
          second.cubit.requestConstellationLayoutForTest(
            algorithm: _OverlappingFreePeople(_positions(second.cubit)),
          );
          await tester.pumpAndSettle();
          final priorPositions = _positions(second.cubit);
          expect(
            priorPositions,
            isNot(expected),
            reason: 'the second session has different priors',
          );
          await _arrange(tester, 'Tidy up');
          final tidied = _positions(second.cubit);
          expect(
            tidied,
            isNot(priorPositions),
            reason: 'the second session has Tidy offsets',
          );
          expect(server.anchors.keys.toSet(), {
            arrangePersonOne,
            arrangePersonTwo,
          }, reason: 'Tidy leaves the free people unpinned');
          final eventsBeforePreview = List.of(server.events);
          final historyBefore = server.snapshots
              .where((s) => s.kind == 1)
              .length;

          await _arrange(tester, 'Layout history');
          await tester.tap(_thumbnailFor(tester, server, source));
          await tester.pumpAndSettle();

          _expectSamePositions(_positions(second.cubit), expected);
          expect(
            server.events,
            eventsBeforePreview,
            reason: 'preview is read only',
          );
          await _tap(tester, 'Restore this');
          _expectSamePositions(_positions(second.cubit), expected);
          expect(server.events.skip(eventsBeforePreview.length), [
            'save:1:1',
            'restore:${source.id}',
          ]);
          expect(server.anchors, source.anchors);
          expect(
            server.snapshots.where((s) => s.kind == 1),
            hasLength(historyBefore + 1),
          );
          // A later ordinary refresh must not reapply the old local Tidy layer.
          await _runWithPumps(tester, second.cubit.load);
          await tester.pumpAndSettle();
          _expectSamePositions(_positions(second.cubit), expected);
        },
      );
    }
  });

  group('automatic history for local and selection actions', () {
    testWidgets(
      'Tidy up saves exactly one snapshot before applying local offsets',
      (tester) async {
        final server = LayoutHistoryServer();
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        h.cubit.requestConstellationLayoutForTest(
          algorithm: _OverlappingFreePeople(_positions(h.cubit)),
        );
        await tester.pumpAndSettle();
        final before = _positions(h.cubit);
        final anchors = Map.of(server.anchors);
        Map<String, Offset?>? atSave;
        server.onSave = () => atSave = _positions(h.cubit);

        await _arrange(tester, 'Tidy up');

        expect(server.snapshots, hasLength(1));
        expect(server.snapshots.single.kind, 1);
        expect(server.snapshots.single.anchors, anchors);
        expect(atSave, before);
        expect(_positions(h.cubit), isNot(before));
        expect(server.batches, isEmpty);
        expect(server.anchors, anchors);
      },
    );

    testWidgets('Gather saves one snapshot before pinning the selection in one '
        'batch', (tester) async {
      final server = LayoutHistoryServer();
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      final selection = await _mount(tester, h);
      final p3 = ConstellationAnchorTarget.person('p3');
      final p4 = ConstellationAnchorTarget.person('p4');
      selection.addAll([p3, p4]);
      await tester.pumpAndSettle();
      final anchors = Map.of(server.anchors);
      final before = _positions(h.cubit);
      Map<String, Offset?>? atSave;
      server.onSave = () => atSave = _positions(h.cubit);

      await _tap(tester, 'Gather');

      expect(server.snapshots, hasLength(1));
      expect(server.snapshots.single.kind, 1);
      expect(server.snapshots.single.anchors, anchors);
      expect(atSave, before);
      expect(server.events.first, startsWith('save:1:'));
      expect(server.events.last, 'apply');
      expect(server.batches, hasLength(1));
      expect(server.batches.single.map((op) => op['targetId']).toSet(), {
        'p3',
        'p4',
      });
      expect(server.anchors.keys.toSet(), {...anchors.keys, p3, p4});
    });
  });

  group('protected favourite replacement and recovery', () {
    final elsewhereOne = {arrangePersonOne: arrangePosition(7, 7)};
    final elsewhereTwo = {arrangePersonTwo: arrangePosition(-8, 8)};

    int kindCount(LayoutHistoryServer server, int kind) =>
        server.snapshots.where((s) => s.kind == kind).length;

    Future<(LayoutHistoryServer, LayoutHistoryHarness)> firstSave(
      WidgetTester tester,
    ) async {
      final server = LayoutHistoryServer();
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      await _mount(tester, h);
      await _arrange(tester, 'Save as favourite');
      expect(server.favourite, isNotNull, reason: 'the first save landed');
      return (server, h);
    }

    testWidgets(
      'a first save writes the favourite without asking and reads the '
      'favourite again after the acknowledgement',
      (tester) async {
        final server = LayoutHistoryServer();
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        final positions = _positions(h.cubit);
        final live = Map.of(server.anchors);
        final logStart = server.operationLog.length;

        await _arrange(tester, 'Save as favourite');

        expect(find.byType(AlertDialog), findsNothing);
        expect(_confirmation(tester), isNull, reason: 'nothing to replace');
        expect(server.mutationRequests, ['ConstellationLayoutSnapshotSave']);
        expect(kindCount(server, 0), 1);
        expect(server.favourite!.anchors, live);
        expect(server.anchors, live);
        _expectSamePositions(_positions(h.cubit), positions);
        final log = server.operationLog.sublist(logStart);
        final acknowledged = log.indexOf(
          'ConstellationLayoutSnapshotSave:done',
        );
        expect(acknowledged, isNot(-1));
        expect(
          log.skip(acknowledged + 1),
          contains('ConstellationLayoutSnapshots'),
          reason: 'the favourite is read again after the save is acknowledged',
        );
      },
    );

    testWidgets(
      'Undo of a first save clears the favourite and Redo brings it back, '
      'each after checking the favourite, without moving the Field',
      (tester) async {
        final (server, h) = await firstSave(tester);
        final saved = Map.of(server.favourite!.anchors);
        final positions = _positions(h.cubit);
        final live = Map.of(server.anchors);

        var logStart = server.operationLog.length;
        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isTrue);
        await tester.pumpAndSettle();
        var log = server.operationLog.sublist(logStart);
        expect(
          server.mutationRequests.last,
          'ConstellationLayoutFavouriteRestore',
        );
        expect(
          _favouriteRestoreIds(server),
          [''],
          reason: 'Undo of a first save clears the favourite',
        );
        expect(
          log.indexOf('ConstellationLayoutSnapshots:done'),
          inInclusiveRange(
            0,
            log.indexOf('ConstellationLayoutFavouriteRestore'),
          ),
          reason: 'Undo reads the favourite before clearing it',
        );
        expect(kindCount(server, 0), 0, reason: 'Undo clears the favourite');
        expect(server.anchors, live);
        _expectSamePositions(_positions(h.cubit), positions);

        logStart = server.operationLog.length;
        expect(await _runWithPumps(tester, h.cubit.redoArrangement), isTrue);
        await tester.pumpAndSettle();
        log = server.operationLog.sublist(logStart);
        expect(
          log.indexOf('ConstellationLayoutSnapshots:done'),
          inInclusiveRange(
            0,
            log.indexOf('ConstellationLayoutFavouriteRestore'),
          ),
          reason: 'Redo reads the favourite before restoring it',
        );
        expect(_favouriteRestoreIds(server), hasLength(2));
        expect(
          _favouriteRestoreIds(server).last,
          isNot(''),
          reason: 'Redo restores the saved favourite rather than clearing',
        );
        expect(server.favourite!.anchors, saved);
        expect(server.anchors, live);
        _expectSamePositions(_positions(h.cubit), positions);
      },
    );

    testWidgets(
      'replacing a favourite asks first: Cancel keeps it, Confirm reads the '
      'favourite before writing and one Undo brings the old one back',
      (tester) async {
        final server = LayoutHistoryServer();
        final f1 = server.seed(
          kind: 0,
          createdAt: DateTime.utc(2026, 10, 24),
          at: {arrangePersonOne: arrangePosition(-5, -2)},
        );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        final positions = _positions(h.cubit);
        final live = Map.of(server.anchors);

        await _arrange(tester, 'Save as favourite');
        expect(_confirmation(tester), isNotNull, reason: 'replace asks first');
        expect(server.mutationRequests, isEmpty);
        await _answerConfirmation(tester, confirm: false);
        expect(_confirmation(tester), isNull);
        expect(
          server.mutationRequests,
          isEmpty,
          reason: 'Cancel writes nothing',
        );
        expect(server.favourite!.id, f1.id);

        await _arrange(tester, 'Save as favourite');
        final logStart = server.operationLog.length;
        await _answerConfirmation(tester, confirm: true);
        final log = server.operationLog.sublist(logStart);
        final save = log.indexOf('ConstellationLayoutSnapshotSave');
        expect(save, isNot(-1));
        expect(
          log.take(save),
          contains('ConstellationLayoutSnapshots:done'),
          reason: 'Confirm refreshes the favourite before replacing it',
        );
        final acknowledged = log.indexOf(
          'ConstellationLayoutSnapshotSave:done',
        );
        expect(acknowledged, isNot(-1));
        expect(
          log.skip(acknowledged + 1),
          contains('ConstellationLayoutSnapshots'),
          reason: 'the replaced favourite is read again after the ack',
        );
        expect(server.favourite!.anchors, live);
        expect(kindCount(server, 0), 1);
        _expectSamePositions(_positions(h.cubit), positions);

        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isTrue);
        await tester.pumpAndSettle();
        expect(server.favourite!.anchors, f1.anchors);
        expect(server.anchors, live);
        _expectSamePositions(_positions(h.cubit), positions);
      },
    );

    testWidgets(
      'a favourite replaced by another session while the confirmation is '
      'open asks again, and Undo then restores the other session favourite',
      (tester) async {
        final server = LayoutHistoryServer()
          ..seed(
            kind: 0,
            createdAt: DateTime.utc(2026, 10, 24),
            at: {arrangePersonOne: arrangePosition(-5, -2)},
          );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        final live = Map.of(server.anchors);

        await _arrange(tester, 'Save as favourite');
        expect(_confirmation(tester), isNotNull);
        final f2 = server.saveFavouriteElsewhere(elsewhereOne);
        final savesBefore = _count(server, 'ConstellationLayoutSnapshotSave');

        await _answerConfirmation(tester, confirm: true);

        expect(
          _count(server, 'ConstellationLayoutSnapshotSave'),
          savesBefore,
          reason: 'a changed favourite is not replaced unseen',
        );
        expect(server.favourite!.id, f2.id);
        expect(_confirmation(tester), isNotNull, reason: 'it asks again');

        await _answerConfirmation(tester, confirm: true);
        expect(server.favourite!.anchors, live);
        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isTrue);
        await tester.pumpAndSettle();
        expect(server.favourite!.anchors, f2.anchors);
      },
    );

    testWidgets(
      'Undo does nothing when another session replaced the saved favourite',
      (tester) async {
        final (server, h) = await firstSave(tester);
        final f3 = server.saveFavouriteElsewhere(elsewhereOne);
        final history = kindCount(server, 1);
        final restores = _count(server, 'ConstellationLayoutFavouriteRestore');

        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isFalse);
        await tester.pumpAndSettle();

        expect(_count(server, 'ConstellationLayoutFavouriteRestore'), restores);
        expect(server.favourite!.id, f3.id, reason: 'F3 is not demoted');
        expect(server.favourite!.anchors, f3.anchors);
        expect(kindCount(server, 1), history, reason: 'no extra history entry');
        expect(
          server.snapshots.where(
            (s) => s.kind == 1 && s.id == f3.id,
          ),
          isEmpty,
          reason: 'F3 is not demoted to history',
        );
      },
    );

    testWidgets(
      'Redo does nothing when another session saved a favourite after Undo',
      (tester) async {
        final (server, h) = await firstSave(tester);
        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isTrue);
        await tester.pumpAndSettle();
        final f4 = server.saveFavouriteElsewhere(elsewhereTwo);
        final restores = _count(server, 'ConstellationLayoutFavouriteRestore');

        expect(await _runWithPumps(tester, h.cubit.redoArrangement), isFalse);
        await tester.pumpAndSettle();

        expect(_count(server, 'ConstellationLayoutFavouriteRestore'), restores);
        expect(server.favourite!.id, f4.id);
        expect(server.favourite!.anchors, f4.anchors);
      },
    );

    for (final step in ['Undo', 'Redo']) {
      testWidgets(
        '$step of a favourite save does nothing when the favourite cannot '
        'be read',
        (tester) async {
          final (server, h) = await firstSave(tester);
          if (step == 'Redo') {
            expect(
              await _runWithPumps(tester, h.cubit.undoArrangement),
              isTrue,
            );
            await tester.pumpAndSettle();
          }
          final favourite = server.favourite?.id;
          final restores = _count(
            server,
            'ConstellationLayoutFavouriteRestore',
          );
          server.rejectSnapshotList = (_) => true;

          final run = step == 'Undo'
              ? h.cubit.undoArrangement
              : h.cubit.redoArrangement;
          expect(await _runWithPumps(tester, run), isFalse);
          await tester.pumpAndSettle();

          expect(
            _count(server, 'ConstellationLayoutFavouriteRestore'),
            restores,
          );
          expect(server.favourite?.id, favourite);
        },
      );
    }

    testWidgets(
      'Undo of a replaced favourite does nothing when the favourite cannot '
      'be read, and the previous favourite stays in history',
      (tester) async {
        final server = LayoutHistoryServer();
        final f1 = server.seed(
          kind: 0,
          createdAt: DateTime.utc(2026, 10, 24),
          at: {arrangePersonOne: arrangePosition(-5, -2)},
        );
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        await _mount(tester, h);
        final live = Map.of(server.anchors);
        await _arrange(tester, 'Save as favourite');
        await _answerConfirmation(tester, confirm: true);
        final replaced = server.favourite!;
        expect(replaced.anchors, live, reason: 'the replace landed');
        final restores = _count(server, 'ConstellationLayoutFavouriteRestore');
        final history = kindCount(server, 1);
        server.rejectSnapshotList = (_) => true;

        expect(await _runWithPumps(tester, h.cubit.undoArrangement), isFalse);
        await tester.pumpAndSettle();

        expect(_count(server, 'ConstellationLayoutFavouriteRestore'), restores);
        expect(server.favourite!.id, replaced.id);
        expect(server.favourite!.anchors, live);
        expect(
          server.snapshots.singleWhere((s) => s.id == f1.id).kind,
          1,
          reason: 'the old favourite is not promoted unseen',
        );
        expect(kindCount(server, 1), history);
      },
    );

    testWidgets(
      'another viewer has no favourite: no Favourite row and Restore '
      'favourite sends nothing',
      (tester) async {
        // The server lists snapshots per viewer (pinned by the owner scope
        // pg test); this viewer's server holds only its own empty history.
        final owner = LayoutHistoryServer();
        final ownerField = (await tester.runAsync(
          () => layoutHistoryHarness(owner),
        ))!;
        await _mount(tester, ownerField);
        await _arrange(tester, 'Save as favourite');
        expect(owner.favourite, isNotNull);

        final viewer = LayoutHistoryServer();
        final h = (await tester.runAsync(() => layoutHistoryHarness(viewer)))!;
        await _mount(tester, h);
        final positions = _positions(h.cubit);
        final pins = Map.of(viewer.anchors);

        await _arrange(tester, 'Restore favourite');
        expect(viewer.mutationRequests, isEmpty);
        expect(viewer.anchors, pins);
        _expectSamePositions(_positions(h.cubit), positions);

        await _arrange(tester, 'Layout history');
        expect(find.text('Favourite'), findsNothing);
        expect(viewer.mutationRequests, isEmpty);
      },
    );

    for (final locale in const [Locale('en'), Locale('ru')]) {
      for (final replace in [false, true]) {
        final path = replace ? 'replaced' : 'first';
        testWidgets(
          '${locale.languageCode}: a $path favourite save that cannot be '
          'read back reports an uncertain outcome, distinct from a failed save',
          (tester) async {
            final failureCopy = _arbCopy(
              locale,
              'constellationFavouriteSaveFailed',
            );
            final uncertainCopy = _arbCopy(
              locale,
              'constellationFavouriteSaveUncertain',
            );
            expect(uncertainCopy, isNot(failureCopy));

            LayoutHistoryServer serverFor() {
              final server = LayoutHistoryServer();
              if (replace) {
                server.seed(
                  kind: 0,
                  createdAt: DateTime.utc(2026, 10, 24),
                  at: {arrangePersonOne: arrangePosition(-5, -2)},
                );
              }
              return server;
            }

            final failed = serverFor()..rejectSnapshot = true;
            final previous = failed.favourite?.id;
            final h1 = (await tester.runAsync(
              () => layoutHistoryHarness(failed),
            ))!;
            await _mount(tester, h1, locale: locale);
            final save = fieldLayoutCopy(tester).constellationSaveFavourite;
            final failure = await _arrangeCollectingNewTexts(
              tester,
              save,
              confirmReplace: replace,
            );
            expect(failed.favourite?.id, previous, reason: 'nothing saved');
            expect(
              _shows(failure, failureCopy),
              isTrue,
              reason: 'a failed save shows the failure message, got $failure',
            );
            expect(_shows(failure, uncertainCopy), isFalse);

            // The save itself is acknowledged; only the read after it fails.
            final uncertain = serverFor()
              ..rejectSnapshotList = (server) => server.snapshotSaves > 0;
            final h2 = (await tester.runAsync(
              () => layoutHistoryHarness(uncertain),
            ))!;
            await _mount(tester, h2, locale: locale);
            final live = Map.of(uncertain.anchors);
            final unknown = await _arrangeCollectingNewTexts(
              tester,
              save,
              confirmReplace: replace,
            );

            expect(uncertain.favourite!.anchors, live, reason: 'it landed');
            expect(
              _shows(unknown, uncertainCopy),
              isTrue,
              reason:
                  'an acknowledged save whose read-back failed says so, '
                  'got $unknown',
            );
            expect(
              _shows(unknown, failureCopy),
              isFalse,
              reason: 'the uncertain outcome is not reported as a failure',
            );
          },
        );
      }
    }
  });
}
