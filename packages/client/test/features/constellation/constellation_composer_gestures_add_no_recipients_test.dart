// On the Field screen, recipients of the graph composer come only from
// explicit intent. Starting next to people, zooming, resizing the window,
// dragging a person onto or beside the draft, tapping a person (manual
// selection off) and dragging the draft over people never change who is
// addressed and never pin anyone. Publishing a Post or a Request from the
// composer ends the session without writing any pin: people moved while
// composing go back to where they were, and the new item is placed by hand
// afterwards.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_apply_via_writes.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';

const _people = ['a', 'b', 'c', 'd'];

/// A server that records writes and never answers them.
final class _SilentAnchorRepository implements ConstellationWriteFake {
  @override
  Future<String> saveLayoutSnapshot({
    required String reason,
    required String clientOpId,
  }) => throw UnimplementedError('snapshots are not used by this test');

  @override
  Future<String> restoreLayoutSnapshot({
    required String snapshotId,
    required String clientOpId,
  }) => throw UnimplementedError('restore is not used by this test');

  @override
  Future<ConstellationAnchorResetResult> reset({
    required String clientOpId,
    bool saveHistory = false,
  }) => throw UnimplementedError('reset is not used by this test');

  final applyCalls = <List<ConstellationAnchorApplyOp>>[];

  List<ConstellationAnchorApplyOp> get ops => [
    for (final call in applyCalls) ...call,
  ];

  @override
  Future<ConstellationAnchorApplyResult> apply({
    required List<ConstellationAnchorApplyOp> ops,
    required ConstellationFieldMembershipFilters params,
  }) {
    applyCalls.add(List.of(ops));
    return Completer<ConstellationAnchorApplyResult>().future;
  }

  @override
  Future<ConstellationAnchorUpsertResult> upsert({
    required ConstellationAnchorTarget target,
    required ConstellationAnchorPosition position,
  }) => throw StateError('Placement must use batched apply');

  @override
  Future<ConstellationAnchorDeleteResult> delete({
    required ConstellationAnchorTarget target,
  }) => throw StateError('Unpin must use batched apply');
}

typedef _Harness = ({
  ConstellationCubit cubit,
  ConstellationComposerCubit composer,
  _SilentAnchorRepository server,
  ComposerHarnessRepository repository,
});

Future<_Harness> _mount(WidgetTester tester) async {
  final repository = ComposerHarnessRepository(
    () => composerHarnessField(peers: _people),
  );
  final server = _SilentAnchorRepository();
  final sync = buildTestRealtimeSync();
  addTearDown(sync.port.dispose);
  final store = ConstellationStoreFixture(
    repository,
    accountId: composerHarnessEgo.id,
    realtime: sync.case_,
  ).store;
  final placement = ConstellationPlacementCase(
    server,
    store,
    FakeClockPort(),
    FakeWakeUpPort(),
    realtime: sync.case_,
    env: const Env.fromEnvironment(),
    logger: Logger('ConstellationComposerGesturesAddNoRecipientsTest'),
  );
  final cubit = ConstellationCubit(
    case_: store,
    placementCase: placement,
    viewer: composerHarnessEgo,
    forwardCase: buildTestForwardCase(
      ComposerHarnessForwardRepository(candidateIds: _people),
    ),
  );
  addTearDown(cubit.close);
  if (cubit.state.status is! StateIsSuccess) {
    await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  }
  final composer = buildComposerHarnessComposer(
    peopleSnapshot: cubit.composerPeople,
    eligible: const {},
    skipForwardLoad: true,
  );
  await pumpComposerHarnessScreen(tester, cubit: cubit, composer: composer);
  await tester.pumpAndSettle();
  return (
    cubit: cubit,
    composer: composer,
    server: server,
    repository: repository,
  );
}

Finder get _canvas => find.byType(GraphView<NodeDetails, EdgeDetails>);

Offset _scenePos(_Harness h, String graphId) =>
    h.cubit.graphController.getPositionOrNullForId(graphId)!;

Offset _globalOf(WidgetTester tester, _Harness h, Offset scene) =>
    tester.getTopLeft(_canvas) +
    h.cubit.graphController.sceneToViewportLocal(scene);

/// Starts the composer right beside person `a`, on the side away from the
/// viewer, with `b`, `c` and `d` all eligible as well.
Future<void> _startBesideA(
  WidgetTester tester,
  _Harness h, {
  BeaconKind kind = BeaconKind.post,
}) async {
  final a = _scenePos(h, 'fp:a');
  final ego = _scenePos(h, 'fp:ego');
  h.composer.start(kind, a + (a - ego) / (a - ego).distance * 60);
  await tester.pumpAndSettle();
  expect(h.cubit.state.isComposing, isTrue);
  expect(h.composer.state.eligible, _people.toSet());
}

/// Drags with a mouse from [from] to [to] (global), in small steps.
Future<void> _mouseDrag(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  const steps = 10;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy((to - from) / steps.toDouble());
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump();
}

Finder _chip(String id) => find.byKey(Key('constellation.composer.chip.$id'));

/// The composer addresses exactly [ids] (sheet chips and count included)
/// and nothing has been written to the server.
void _expectAddressed(
  _Harness h,
  Set<String> ids, {
  required String after,
}) {
  expect(h.composer.state.selected, ids, reason: after);
  for (final id in _people) {
    expect(
      _chip(id),
      ids.contains(id) ? findsOneWidget : findsNothing,
      reason: '$after: chip for $id',
    );
  }
  expect(
    find.text(L10nEn().constellationComposerRecipients(ids.length)),
    findsOneWidget,
    reason: '$after: the sheet counts ${ids.length} recipients',
  );
  expect(h.server.ops, isEmpty, reason: '$after: nothing is pinned');
}

void _expectNobodyAddressed(_Harness h, {required String after}) =>
    _expectAddressed(h, const {}, after: after);

/// Drags person [id] to scene point [target] and returns where it lands.
Future<Offset> _dragPersonTo(
  WidgetTester tester,
  _Harness h,
  String id,
  Offset target,
) async {
  await _mouseDrag(
    tester,
    tester.getCenter(find.byKey(TestIds.key(TestIds.graphNode(id)))),
    _globalOf(tester, h, target),
  );
  await tester.pumpAndSettle();
  return _scenePos(h, 'fp:$id');
}

/// Upserts the server received, by target.
List<Object> _upsertTargets(_Harness h) => [
  for (final op in h.server.ops)
    if (op.kind == ConstellationAnchorOpKind.upsert) op.target,
];

void main() {
  for (final kind in const [BeaconKind.post, BeaconKind.request]) {
    testWidgets(
      'starting a ${kind.name} beside three people addresses nobody',
      (tester) async {
        final h = await _mount(tester);
        await _startBesideA(tester, h, kind: kind);

        _expectNobodyAddressed(h, after: 'start');
      },
    );
  }

  for (final picked in const [
    <String>{},
    {'b', 'd'},
  ]) {
    testWidgets(
      'zooming and resizing while composing preserve $picked without pins',
      (tester) async {
        final h = await _mount(tester);
        await _startBesideA(tester, h);
        if (picked.isNotEmpty) {
          await h.composer.toggle('d');
          h.composer.toggleTag('t1', const ['b']);
          await tester.pumpAndSettle();
        }
        final beforeZoom = h.composer.state.selected;
        final duringZoom = <Set<String>>[];
        final scale = h.cubit.graphController.cameraScale;

        for (final delta in const [-300.0, 300.0, 300.0]) {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(_canvas),
              scrollDelta: Offset(0, delta),
            ),
          );
          await tester.pumpAndSettle();
          duringZoom.add(h.composer.state.selected);
          expect(_upsertTargets(h), isEmpty);
        }
        expect(
          h.cubit.graphController.cameraScale,
          isNot(scale),
          reason: 'the wheel really zoomed the camera',
        );

        for (final size in const [Size(375, 667), Size(1280, 800)]) {
          tester.view.physicalSize = size * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
          await pumpComposerHarnessScreen(
            tester,
            cubit: h.cubit,
            composer: h.composer,
            size: size,
          );
          await tester.pumpAndSettle();
          expect(MediaQuery.sizeOf(tester.element(_canvas)), size);
          expect(h.cubit.state.isComposing, isTrue);
          duringZoom.add(h.composer.state.selected);
          expect(_upsertTargets(h), isEmpty);
        }
        expect(beforeZoom, picked);
        expect(duringZoom, everyElement(equals(picked)));
        _expectAddressed(h, picked, after: 'zoom and resize');
      },
    );
  }
  testWidgets('a tap outside manual selection changes no recipients or pins', (
    tester,
  ) async {
    final h = await _mount(tester);
    await _startBesideA(tester, h);
    final before = _scenePos(h, 'fp:b');
    expect(h.composer.state.manualSelectionEnabled, isFalse);
    final marker = find
        .byKey(TestIds.key(TestIds.graphNode('b')))
        .hitTestable();
    expect(marker, findsOneWidget);
    await tester.tap(marker);
    await tester.pumpAndSettle();
    _expectNobodyAddressed(h, after: 'tap with manual selection off');
    expect(_scenePos(h, 'fp:b'), before);
    expect(h.cubit.state.isComposing, isTrue);
  });

  testWidgets(
    'dragging people onto and beside the draft addresses and pins nobody',
    (tester) async {
      final h = await _mount(tester);
      await _startBesideA(tester, h);

      // Right on top of the draft.
      final dBefore = _scenePos(h, 'fp:d');
      final draft = _scenePos(h, 'fd:draft');
      final dDropped = await _dragPersonTo(tester, h, 'd', draft);
      expect((dDropped - dBefore).distance, greaterThan(20));
      expect((dDropped - draft).distance, lessThan(8));
      _expectNobodyAddressed(h, after: 'drop on the draft');

      // Next to the draft, clear of it: on the far side from the viewer.
      final ego = _scenePos(h, 'fp:ego');
      final beside = draft + (draft - ego) / (draft - ego).distance * 70;
      final cBefore = _scenePos(h, 'fp:c');
      final cDropped = await _dragPersonTo(tester, h, 'c', beside);
      expect((cDropped - cBefore).distance, greaterThan(20));
      expect((cDropped - beside).distance, lessThan(8));
      expect(
        (cDropped - _scenePos(h, 'fd:draft')).distance,
        greaterThan(40),
        reason: 'the person sits beside the draft, not on it',
      );
      _expectNobodyAddressed(h, after: 'drop beside the draft');
    },
  );

  testWidgets(
    'a person dropped beside the draft adds nobody to recipients already '
    'picked',
    (tester) async {
      final h = await _mount(tester);
      await _startBesideA(tester, h);
      await h.composer.toggle('a');
      await tester.pumpAndSettle();
      _expectAddressed(h, const {'a'}, after: 'hand pick');

      final draft = _scenePos(h, 'fd:draft');
      final ego = _scenePos(h, 'fp:ego');
      await _dragPersonTo(
        tester,
        h,
        'b',
        draft + (draft - ego) / (draft - ego).distance * 70,
      );

      _expectAddressed(h, const {'a'}, after: 'drop beside the draft');
    },
  );

  testWidgets(
    'leaving the composing phase pins nobody, even a person moved while '
    'composing who is addressed',
    (tester) async {
      final h = await _mount(tester);
      final dHome = _scenePos(h, 'fp:d');
      await _startBesideA(tester, h);
      await h.composer.toggle('d');
      await tester.pumpAndSettle();
      final dDropped = await _dragPersonTo(
        tester,
        h,
        'd',
        _scenePos(h, 'fd:draft'),
      );
      expect((dDropped - dHome).distance, greaterThan(20));

      final addressed = h.composer.state.selected;
      h.cubit.exitComposing();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(h.cubit.state.isComposing, isFalse);
      expect(addressed, {'d'});
      expect(_upsertTargets(h), isEmpty, reason: 'no person pin is written');
      expect(
        (_scenePos(h, 'fp:d') - dHome).distance,
        lessThan(1),
        reason: 'the moved person returns to where it was before composing',
      );
    },
  );

  for (final kind in const [BeaconKind.post, BeaconKind.request]) {
    testWidgets(
      'publishing a ${kind.name} from the composer pins nobody, writes no '
      'anchor for the new item and puts moved people back',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final h = await _mount(tester);
        final dHome = _scenePos(h, 'fp:d');
        final cHome = _scenePos(h, 'fp:c');
        await _startBesideA(tester, h, kind: kind);
        await h.composer.toggle('d');
        await tester.pumpAndSettle();
        final draft = _scenePos(h, 'fd:draft');
        final ego = _scenePos(h, 'fp:ego');
        await _dragPersonTo(tester, h, 'd', draft);
        await _dragPersonTo(
          tester,
          h,
          'c',
          draft + (draft - ego) / (draft - ego).distance * 70,
        );
        final addressed = h.composer.state.selected;

        // The server draft the full form publishes.
        await h.composer.contentChanged();
        await tester.pumpAndSettle();
        final newId = h.composer.createCubit!.state.draftId!;
        expect(newId, isNotEmpty);

        await tester.tap(
          find.byKey(const Key('constellation.composer.create_button')),
        );
        await tester.pumpAndSettle();
        final intent = navigator.intents.single;
        expect(
          intent.method,
          kind == BeaconKind.post ? 'createPost' : 'createBeacon',
        );
        expect(intent.args['initialRecipientIds'], addressed);

        // The full form publishes: the new item is on the Field from now on.
        h.repository.fieldBuilder = () =>
            composerHarnessField(peers: _people).copyWith(
              requests: [
                ConstellationRequest(
                  id: newId,
                  authorId: composerHarnessEgo.id,
                  title: 'Just published',
                  status: 0,
                  needs: const ['tools'],
                ),
              ],
            );
        (intent.args['onPublished']! as VoidCallback)();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(h.cubit.state.isComposing, isFalse);
        expect(h.composer.createCubit, isNull);
        expect(
          _upsertTargets(h),
          isNot(contains(ConstellationAnchorTarget.beacon(newId))),
          reason: 'the new item is placed by hand, not at the draft point',
        );
        expect(
          _upsertTargets(h),
          isEmpty,
          reason: 'publishing writes no person pin',
        );
        expect(h.server.ops, isEmpty);
        for (final (id, home) in [('d', dHome), ('c', cHome)]) {
          expect(
            (_scenePos(h, 'fp:$id') - home).distance,
            lessThan(1),
            reason: '$id returns to where it was before composing',
          );
        }
        expect(addressed, {'d'});
      },
    );
  }

  testWidgets(
    'dragging the draft by its own hit target over people moves it and '
    'addresses nobody',
    (tester) async {
      final h = await _mount(tester);
      await _startBesideA(tester, h);
      final draftBefore = _scenePos(h, 'fd:draft');

      // First next to `b` (not covering it), then right on top of `d`.
      for (final (id, beside) in const [('b', true), ('d', false)]) {
        final person = _scenePos(h, 'fp:$id');
        final from = _scenePos(h, 'fd:draft');
        final target = beside
            ? person + (from - person) / (from - person).distance * 50
            : person;
        await _mouseDrag(
          tester,
          _globalOf(tester, h, from),
          _globalOf(tester, h, target),
        );
        await tester.pumpAndSettle();
        expect(
          (_scenePos(h, 'fd:draft') - target).distance,
          lessThan(8),
          reason: 'the draft follows the drag to $id',
        );
        expect(
          _scenePos(h, 'fp:$id'),
          person,
          reason: 'the drag moved the draft, not $id',
        );
        _expectNobodyAddressed(h, after: 'draft dragged to $id');
      }
      expect(
        (_scenePos(h, 'fd:draft') - draftBefore).distance,
        greaterThan(20),
      );
    },
  );
}
