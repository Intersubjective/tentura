// While composing, the viewer may drag people anywhere, even onto the draft.
// A dropped person stays where it was dropped for the rest of the session,
// but a drop is never recipient intent: it adds nobody. Nothing is written
// while composing, and nothing is written when the session ends either:
// sending or cancelling pins nobody, and every person moved while composing
// returns to its place. Placing the new item is a manual step afterwards.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart' show Key, VoidCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/env.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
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

const _pinnedAt = ConstellationAnchorPosition(
  xUnits: 0.45,
  yUnits: 0.45,
  coordinateSpaceVersion: 1,
);

ConstellationField _field({required bool pinA}) {
  final base = composerHarnessField();
  if (!pinA) return base;
  return base.copyWith(
    anchorProjection: ConstellationAnchorProjection(
      revision: ConstellationAnchorRevision(BigInt.one),
      anchors: [
        ConstellationAnchor(
          target: ConstellationAnchorTarget.person('a'),
          position: _pinnedAt,
          revision: ConstellationAnchorRevision(BigInt.one),
          placedAt: DateTime.utc(2026, 10, 9),
        ),
      ],
      pinnedPeers: const [ConstellationPerson(id: 'a')],
      pinnedRequests: const [],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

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

/// [peopleLoaded] seeds the composer with its audience, as a harness can;
/// the screen's composer starts with none and loads it when a session opens.
Future<_Harness> _mount(
  WidgetTester tester, {
  required bool pinA,
  bool peopleLoaded = true,
}) async {
  final repository = ComposerHarnessRepository(() => _field(pinA: pinA));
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
    logger: Logger('ConstellationComposerPersonDropTest'),
  );
  final cubit = ConstellationCubit(
    case_: store,
    placementCase: placement,
    viewer: composerHarnessEgo,
    forwardCase: buildTestForwardCase(ComposerHarnessForwardRepository()),
  );
  addTearDown(cubit.close);
  if (cubit.state.status is! StateIsSuccess) {
    await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  }
  final composer = buildComposerHarnessComposer(
    peopleSnapshot: cubit.composerPeople,
    eligible: peopleLoaded ? const {'a'} : const {},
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

/// Opens the composer a little away from person `a`, its only addressee, and
/// returns where `a` stood on the Field before the session.
Future<Offset> _startComposer(WidgetTester tester, _Harness h) async {
  final controller = h.cubit.graphController;
  final a = controller.getPositionOrNullForId('fp:a')!;
  final ego = controller.getPositionOrNullForId('fp:ego')!;
  // Away from the person and the viewer, inside the canvas.
  final away = a + (a - ego) / (a - ego).distance * 160;
  h.composer.start(BeaconKind.post, away);
  await tester.pumpAndSettle();
  expect(h.cubit.state.isComposing, isTrue);
  expect(
    h.composer.state.selected,
    isEmpty,
    reason: 'starting next to a person does not address them',
  );
  return a;
}

/// Person `a` stands where it stood before the session, to under a pixel.
void _expectABackAt(_Harness h, Offset home, {required Offset dropped}) {
  expect((dropped - home).distance, greaterThan(20), reason: 'it was moved');
  expect(
    (h.cubit.graphController.getPositionOrNullForId('fp:a')! - home).distance,
    lessThan(1),
    reason: 'the person returns to where it was before the session',
  );
}

Offset _draftAt(_Harness h) =>
    h.cubit.graphController.getPositionOrNullForId('fd:draft')!;

/// Drags person `a` onto the draft and returns where it lands.
Future<Offset> _dragAOntoDraft(WidgetTester tester, _Harness h) async {
  final controller = h.cubit.graphController;
  final before = controller.getPositionOrNullForId('fp:a')!;
  final target = _draftAt(h);
  final viewportDelta =
      controller.sceneToViewportLocal(target) -
      controller.sceneToViewportLocal(before);
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(TestIds.key(TestIds.graphNode('a')))),
    kind: PointerDeviceKind.mouse,
  );
  const steps = 10;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(viewportDelta / steps.toDouble());
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump();
  return controller.getPositionOrNullForId('fp:a')!;
}

void main() {
  testWidgets(
    'a pinned person stays on its pin when the composer opens before its '
    'people have loaded',
    (tester) async {
      final h = await _mount(tester, pinA: true, peopleLoaded: false);
      final controller = h.cubit.graphController;
      final pin = constellationV1AnchorToPoint(_pinnedAt);
      final pinOffset = Offset(pin.x, pin.y);
      expect(
        (controller.getPositionOrNullForId('fp:a')! - pinOffset).distance,
        lessThan(1),
      );
      final ego = controller.getPositionOrNullForId('fp:ego')!;
      // The first composing pass has no audience yet, so the person leaves
      // the scene and comes back once the composer has loaded its people.
      h.composer.start(
        BeaconKind.post,
        pinOffset + (pinOffset - ego) / (pinOffset - ego).distance * 160,
      );
      await tester.pumpAndSettle();

      expect(h.cubit.state.isComposing, isTrue);
      expect(h.composer.state.eligible, contains('a'));
      expect(
        (controller.getPositionOrNullForId('fp:a')! - pinOffset).distance,
        lessThan(1),
        reason: 'opening the composer does not move a pinned person',
      );
    },
  );

  testWidgets('a person dropped on the draft stays there and is not '
      'addressed', (tester) async {
    final h = await _mount(tester, pinA: false);
    await _startComposer(tester, h);

    final dropped = await _dragAOntoDraft(tester, h);
    expect(
      (dropped - _draftAt(h)).distance,
      lessThan(4),
      reason: 'the person lands on the draft',
    );

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(
      h.cubit.graphController.getPositionOrNullForId('fp:a'),
      dropped,
      reason: 'the person does not snap back',
    );
    expect(
      h.composer.state.selected,
      isEmpty,
      reason: 'a drop is not recipient intent',
    );
    expect(h.server.ops, isEmpty, reason: 'nothing is written while composing');
  });

  for (final kind in const [BeaconKind.post, BeaconKind.request]) {
    testWidgets(
      'successful ${kind.name} publication restores the dropped person and leaves placement manual',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final h = await _mount(tester, pinA: false);
        final home = h.cubit.graphController.getPositionOrNullForId('fp:a')!;
        final ego = h.cubit.graphController.getPositionOrNullForId('fp:ego')!;
        h.composer.start(
          kind,
          home + (home - ego) / (home - ego).distance * 160,
        );
        await tester.pumpAndSettle();
        expect(h.composer.state.eligible, contains('a'));
        final dropped = await _dragAOntoDraft(tester, h);
        await tester.pumpAndSettle();
        expect((dropped - _draftAt(h)).distance, lessThan(4));
        expect(h.server.ops, isEmpty);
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
        h.repository.fieldBuilder = () => _field(pinA: false).copyWith(
          requests: [
            ConstellationRequest(
              id: newId,
              authorId: composerHarnessEgo.id,
              title: 'Published on the Field',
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
        final upserts = [
          for (final op in h.server.ops)
            if (op.kind == ConstellationAnchorOpKind.upsert) op.target,
        ];
        expect(
          upserts,
          isNot(contains(ConstellationAnchorTarget.beacon(newId))),
        );
        expect(upserts, isNot(contains(ConstellationAnchorTarget.person('a'))));
        expect(h.server.ops, isEmpty);
        _expectABackAt(h, home, dropped: dropped);
        expect(intent.args, isNot(contains('initialRecipientIds')));
      },
    );
  }

  testWidgets('a cancelled session writes nothing and puts people back', (
    tester,
  ) async {
    final h = await _mount(tester, pinA: false);
    final home = await _startComposer(tester, h);
    final dropped = await _dragAOntoDraft(tester, h);
    await tester.pumpAndSettle();

    final addressed = h.composer.state.selected;
    await h.composer.cancel();
    await h.composer.finish();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(h.cubit.state.isComposing, isFalse);
    expect(h.server.ops, isEmpty);
    _expectABackAt(h, home, dropped: dropped);
    expect(addressed, isEmpty);
  });

  testWidgets('a pinned person returns to its pin after sending', (
    tester,
  ) async {
    final h = await _mount(tester, pinA: true);
    final pin = constellationV1AnchorToPoint(_pinnedAt);
    final pinOffset = Offset(pin.x, pin.y);
    expect(
      (h.cubit.graphController.getPositionOrNullForId('fp:a')! - pinOffset)
          .distance,
      lessThan(1),
      reason: 'the person starts at its pin',
    );
    await _startComposer(tester, h);
    final dropped = await _dragAOntoDraft(tester, h);
    await tester.pumpAndSettle();
    expect((dropped - pinOffset).distance, greaterThan(20));
    expect(h.composer.state.selected, isEmpty);

    await h.composer.finish();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(h.server.ops, isEmpty, reason: 'the existing pin is not moved');
    expect(
      (h.cubit.graphController.getPositionOrNullForId('fp:a')! - pinOffset)
          .distance,
      lessThan(1),
      reason: 'the person is back at its pin',
    );
  });
}
