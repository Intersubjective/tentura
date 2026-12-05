@TestOn('vm')
library;

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_anchor_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/ui/bloc/screen_state.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _ego = Profile(id: 'ego', displayName: 'Ego');
const _peerId = 'am';
const _phantomId = 'PH0123456789ab';
const _phantomTarget = ConstellationAnchorPhantomTarget(_phantomId);
final _peerTarget = ConstellationAnchorTarget.person(_peerId);
final _createdAt = DateTime.utc(2026, 11, 12, 10);
const _size = Size(375, 667);

final _phantom = Phantom(
  id: _phantomId,
  displayName: 'Anna Petrova',
  hasPrivateAvatar: false,
  ownTagIds: const [],
  inviteState: PhantomInviteState.none,
  createdAt: _createdAt,
);

final _peer = ConstellationPerson(id: _peerId, displayName: 'Annabel');

ConstellationAnchorRevision _revision(int value) =>
    ConstellationAnchorRevision(BigInt.from(value));

/// In-memory anchor store for widget drag tests.
final class _Server implements ConstellationAnchorRepositoryPort {
  _Server([
    Map<ConstellationAnchorTarget, (double, double)> seeded = const {},
  ]) {
    for (final MapEntry(key: target, value: (x, y)) in seeded.entries) {
      anchors[target] = ConstellationAnchor(
        target: target,
        position: ConstellationAnchorPosition(
          xUnits: x,
          yUnits: y,
          coordinateSpaceVersion: 1,
        ),
        revision: _revision(revision),
        placedAt: _createdAt,
      );
    }
  }

  int revision = 7;
  final anchors = <ConstellationAnchorTarget, ConstellationAnchor>{};
  final applies = <List<ConstellationAnchorApplyOp>>[];

  @override
  Future<ConstellationAnchorApplyResult> apply({
    required List<ConstellationAnchorApplyOp> ops,
    required ConstellationFieldMembershipFilters params,
  }) async {
    applies.add(List.of(ops));
    for (final op in ops) {
      if (op.kind != ConstellationAnchorOpKind.upsert) continue;
      expect(
        ConstellationAnchorPosition.validate(
          xUnits: op.position!.xUnits,
          yUnits: op.position!.yUnits,
          coordinateSpaceVersion: op.position!.coordinateSpaceVersion,
        ),
        isA<ConstellationAnchorPositionValid>(),
        reason: '${op.target} written out of range',
      );
    }
    final before = revision;
    final results = <ConstellationAnchorOpResult>[];
    for (final op in ops) {
      revision++;
      switch (op.kind) {
        case ConstellationAnchorOpKind.delete:
          anchors.remove(op.target);
          results.add(
            ConstellationAnchorOpResult(
              clientOpId: op.clientOpId,
              status: ConstellationAnchorOpStatus.ok,
              resultingTargetRevision: _revision(revision),
              target: op.target,
            ),
          );
        case ConstellationAnchorOpKind.upsert:
          final anchor = ConstellationAnchor(
            target: op.target,
            position: op.position!,
            revision: _revision(revision),
            placedAt: _createdAt,
          );
          anchors[op.target] = anchor;
          results.add(
            ConstellationAnchorOpResult(
              clientOpId: op.clientOpId,
              status: ConstellationAnchorOpStatus.ok,
              resultingTargetRevision: _revision(revision),
              target: op.target,
              anchor: anchor,
            ),
          );
      }
    }
    return ConstellationAnchorApplyResult(
      beforeRevision: _revision(before),
      afterRevision: _revision(revision),
      results: results,
    );
  }

  @override
  Future<String> saveLayoutSnapshot({
    required String reason,
    required String clientOpId,
  }) => throw UnimplementedError();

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

final class _FieldsWithPhantoms implements ConstellationRepositoryPort {
  _FieldsWithPhantoms(this.server);

  final _Server server;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => ConstellationField(
    loadedAt: _createdAt,
    context: '',
    peers: [
      ConstellationPerson(id: _ego.id, displayName: _ego.displayName!),
      _peer,
    ],
    edges: [
      ConstellationTrustEdgeEntity(src: _ego.id, dst: _peerId, tier: 1),
    ],
    phantoms: [_phantom],
    anchorProjection: ConstellationAnchorProjection(
      revision: _revision(server.revision),
      anchors: server.anchors.values.toList(),
      pinnedPeers: [
        if (server.anchors.containsKey(_peerTarget)) _peer,
      ],
      pinnedRequests: const [],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

typedef _Harness = ({
  _Server server,
  ConstellationCubit cubit,
  ConstellationPlacementCase placement,
  ConstellationSelectionCubit selection,
});

Future<_Harness> _mount(
  WidgetTester tester, {
  Map<ConstellationAnchorTarget, (double, double)> seeded = const {},
}) async {
  final server = _Server(seeded);
  final sync = buildTestRealtimeSync();
  final store = ConstellationStoreFixture(
    _FieldsWithPhantoms(server),
    accountId: _ego.id,
    realtime: sync.case_,
  ).store;
  final placement = ConstellationPlacementCase(
    server,
    store,
    FakeClockPort(),
    FakeWakeUpPort(),
    realtime: sync.case_,
    env: const Env.fromEnvironment(),
    logger: Logger('ConstellationPhantomArrangingDragTest'),
  );
  final cubit = ConstellationCubit(
    case_: store,
    placementCase: placement,
    viewer: _ego,
  );
  final selection = constellationSelectionForFieldBodyTests();
  addTearDown(() async {
    await selection.close();
    await cubit.close();
    await placement.dispose();
    await sync.port.dispose();
  });
  await tester.runAsync(
    () => cubit.stream.firstWhere((state) => state.status is StateIsSuccess),
  );
  await pumpConstellationBody(
    tester,
    cubit,
    size: _size,
    locale: const Locale('ru'),
    touchNodeDragLocked: false,
    withSelectionCubit: true,
    arrangeV2Enabled: true,
  );
  await stabilizeConstellationFieldChromeForTests(tester, cubit);
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await frameConstellationFieldAtCloseDetailForTests(tester, cubit);
  return (
    server: server,
    cubit: cubit,
    placement: placement,
    selection: selection,
  );
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Offset _scene(ConstellationCubit cubit, String graphId) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(graphId);
  expect(point, isNotNull, reason: '$graphId must be laid out');
  return Offset(point!.x, point.y);
}

Offset _phantomScreenCenter(WidgetTester tester, ConstellationCubit cubit) {
  final graphId = FieldPhantomNode.graphIdFor(_phantomId);
  final point = cubit.graphController.renderSnapshot.resolvePosition(graphId)!;
  return cubit.graphController.sceneToViewportLocal(Offset(point.x, point.y));
}

Future<TestGesture> _press(
  WidgetTester tester,
  Offset from,
  Offset to, {
  required ConstellationSelectionCubit selection,
  PointerDeviceKind kind = PointerDeviceKind.touch,
  bool unlockTouchNodeDrags = true,
}) async {
  final gesture = await startConstellationFieldGesture(
    tester,
    from,
    kind: kind,
    selection: selection,
    unlockTouchNodeDrags: unlockTouchNodeDrags,
  );
  await _frames(tester);
  for (var i = 1; i <= 8; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / 8)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  return gesture;
}

void main() {
  test(
    'constellationGraphNodeIdForTarget maps phantom anchors to fh graph ids',
    () {
      expect(
        constellationGraphNodeIdForTarget(_phantomTarget),
        FieldPhantomNode.graphIdFor(_phantomId),
      );
    },
  );

  test(
    'anchorTargetForNode maps FieldPhantomNode to a phantom anchor target',
    () async {
      final sync = buildTestRealtimeSync();
      final store = ConstellationStoreFixture(
        _FieldsWithPhantoms(_Server({_phantomTarget: (1, 2)})),
        accountId: _ego.id,
        realtime: sync.case_,
      ).store;
      final cubit = ConstellationCubit(case_: store, viewer: _ego);
      addTearDown(() async {
        await cubit.close();
        await sync.port.dispose();
      });
      await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
      final phantomNode = cubit.graphController.nodes
          .whereType<FieldPhantomNode>()
          .singleWhere((node) => node.id == _phantomId);
      expect(cubit.anchorTargetForNode(phantomNode), _phantomTarget);
      expect(cubit.canDragNode(phantomNode), isTrue);
    },
  );

  testWidgets('Arranging lifts and moves a placeholder at 375 RU', (
    tester,
  ) async {
    final h = await _mount(
      tester,
      seeded: {
        _phantomTarget: (1, 0),
        _peerTarget: (-1, 1),
      },
    );
    h.selection.enterArranging();
    await tester.pumpAndSettle();
    expect(h.selection.state.arranging, isTrue);
    expect(find.text('Anna Petrova'), findsWidgets);
    final phantomGraphId = FieldPhantomNode.graphIdFor(_phantomId);
    final start = _scene(h.cubit, phantomGraphId);
    final phantomNode = h.cubit.graphController.nodePayloadForId(
      phantomGraphId,
    )!;
    final group = h.selection.state.dragGroupFor(_phantomTarget);
    h.cubit.beginDragExisting(target: _phantomTarget, group: group);
    final proposed = start + const Offset(70, -50);
    final clamped = h.cubit.clampClusterDragPosition(phantomNode, proposed);
    h.cubit.updateDragPresentation(
      nodeId: phantomNode.id,
      sceneCentre: clamped,
    );
    await _frames(tester);
    expect((_scene(h.cubit, phantomGraphId) - start).distance, greaterThan(30));
    await h.cubit.onExistingNodeDrop(
      target: _phantomTarget,
      sceneCentre: clamped,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(h.server.applies, isNotEmpty);
    expect(
      h.server.applies.single.any((op) => op.target == _phantomTarget),
      isTrue,
    );
  });

  testWidgets('multi-select moves a placeholder and a person together', (
    tester,
  ) async {
    final h = await _mount(
      tester,
      seeded: {
        _phantomTarget: (0.5, 0),
        _peerTarget: (-0.5, 1),
      },
    );
    h.selection
      ..toggle(_phantomTarget)
      ..toggle(_peerTarget);
    enterConstellationArrangingForTests(h.selection);
    await _frames(tester);
    final phantomGraphId = FieldPhantomNode.graphIdFor(_phantomId);
    final peerGraphId = 'fp:$_peerId';
    final phantomStart = _scene(h.cubit, phantomGraphId);
    final peerStart = _scene(h.cubit, peerGraphId);
    final phantomNode = h.cubit.graphController.nodePayloadForId(
      phantomGraphId,
    )!;
    final group = h.selection.state.dragGroupFor(_phantomTarget);
    h.cubit.beginDragExisting(target: _phantomTarget, group: group);
    final proposed = phantomStart + const Offset(80, 40);
    final clamped = h.cubit.clampClusterDragPosition(phantomNode, proposed);
    h.cubit.updateDragPresentation(
      nodeId: phantomNode.id,
      sceneCentre: clamped,
    );
    await _frames(tester);
    final delta = _scene(h.cubit, phantomGraphId) - phantomStart;
    expect(delta.distance, greaterThan(25));
    expect(_scene(h.cubit, peerGraphId) - peerStart, delta);
    await h.cubit.onExistingNodeDrop(
      target: _phantomTarget,
      sceneCentre: clamped,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('touch drags stay locked until Arranging is on', (tester) async {
    final h = await _mount(tester, seeded: {_phantomTarget: (1, 0)});
    applyConstellationTouchDragTestPolicy(
      h.selection,
      touchNodeDragLocked: true,
    );
    await tester.pumpAndSettle();
    final phantomGraphId = FieldPhantomNode.graphIdFor(_phantomId);
    final start = _scene(h.cubit, phantomGraphId);
    final from = _phantomScreenCenter(tester, h.cubit);
    final gesture = await startConstellationFieldGesture(
      tester,
      from,
      kind: PointerDeviceKind.touch,
      selection: h.selection,
      unlockTouchNodeDrags: false,
    );
    await _frames(tester);
    await gesture.moveTo(from + const Offset(100, 0));
    await tester.pumpAndSettle();
    await gesture.up();
    expect(_scene(h.cubit, phantomGraphId), start);
    expect(h.server.applies, isEmpty);
  });

  testWidgets(
    'a placeholder drags while Arranging mode is off (desktop path)',
    (
      tester,
    ) async {
      final h = await _mount(tester, seeded: {_phantomTarget: (0, 1)});
      expect(h.selection.state.arranging, isFalse);
      final phantomGraphId = FieldPhantomNode.graphIdFor(_phantomId);
      final start = _scene(h.cubit, phantomGraphId);
      final phantomNode = h.cubit.graphController.nodePayloadForId(
        phantomGraphId,
      )!;
      h.cubit.beginDragExisting(target: _phantomTarget);
      final proposed = start + const Offset(90, -30);
      final clamped = h.cubit.clampClusterDragPosition(phantomNode, proposed);
      h.cubit.updateDragPresentation(
        nodeId: phantomNode.id,
        sceneCentre: clamped,
      );
      await _frames(tester);
      expect(
        (_scene(h.cubit, phantomGraphId) - start).distance,
        greaterThan(25),
      );
      await h.cubit.onExistingNodeDrop(
        target: _phantomTarget,
        sceneCentre: clamped,
      );
      await tester.pumpAndSettle();
    },
  );

  test('Field re-fetch keeps a moved phantom anchor (wire path)', () async {
    const fetch = 'ConstellationFieldFetch';
    const apply = 'ConstellationAnchorsApply';
    const initial = ConstellationAnchorPosition(
      xUnits: 1,
      yUnits: 0,
      coordinateSpaceVersion: 1,
    );
    const moved = ConstellationAnchorPosition(
      xUnits: 3.25,
      yUnits: -1.5,
      coordinateSpaceVersion: 1,
    );
    var fieldJson = _wireField(anchors: [initial]);
    final sent = <WireSent>[];
    await withRemoteWire(
      {fetch: fieldJson, apply: _wireApply(moved)},
      sent,
      (remote) async {
        final sync = buildTestRealtimeSync();
        final store = ConstellationFieldStoreCase(
          ConstellationRepository(remote),
          _AccountPort(Stream.value(_ego.id)),
          FakeClockPort(),
          FakeWakeUpPort(),
          sync.case_,
          env: const Env.fromEnvironment(),
          logger: Logger('PhantomDragWire'),
        );
        addTearDown(() async {
          await store.dispose();
          await sync.port.dispose();
        });
        final placement = ConstellationPlacementCase(
          ConstellationAnchorRepository(remote),
          store,
          FakeClockPort(),
          FakeWakeUpPort(),
          realtime: sync.case_,
          env: const Env.fromEnvironment(),
          logger: Logger('PhantomDragWirePlacement'),
        );
        final cubit = ConstellationCubit(
          case_: store,
          placementCase: placement,
          viewer: _ego,
        );
        addTearDown(() async {
          await cubit.close();
          await placement.dispose();
        });
        await cubit.load();
        final node = cubit.graphController.nodes
            .whereType<FieldPhantomNode>()
            .single;
        expect(cubit.canDragNode(node), isTrue);
        cubit.beginDragExisting(target: _phantomTarget);
        await cubit.onExistingNodeDrop(
          target: _phantomTarget,
          sceneCentre: const Offset(3900, 3500),
        );
        await Future<void>.delayed(Duration.zero);
        fieldJson = _wireField(anchors: [moved]);
        await cubit.load();
        final anchor = cubit.state.field!.resolvedAnchorProjection.anchors
            .singleWhere((a) => a.target == _phantomTarget);
        expect(anchor.position.xUnits, closeTo(moved.xUnits, 1e-6));
        expect(anchor.position.yUnits, closeTo(moved.yUnits, 1e-6));
      },
      responseFor: (request) async {
        if (request.operationName == fetch) return fieldJson;
        return _wireApply(moved);
      },
    );
  });
}

final class _AccountPort implements ConstellationAccountPort {
  _AccountPort(this.currentAccountChanges);

  @override
  final Stream<String> currentAccountChanges;
}

Map<String, dynamic> _wireField({
  required List<ConstellationAnchorPosition> anchors,
}) => {
  '__typename': 'query_root',
  'constellationField': {
    '__typename': 'v2_ConstellationField',
    'loadedAt': _createdAt.toIso8601String(),
    'context': '',
    'peersCapped': false,
    'requestsCapped': false,
    'directContactIds': [],
    'peers': [
      {
        '__typename': 'v2_ConstellationPeer',
        'id': _peerId,
        'contactOnly': false,
        'displayName': 'Annabel',
        'handle': null,
        'image': null,
        'isNew': false,
        'pinState': null,
        'presence': 'visible',
        'temporaryBeaconId': null,
        'bondContexts': [],
        'visible': true,
      },
    ],
    'edges': [],
    'requests': [],
    'posts': [],
    'memberWebs': [],
    'phantoms': [
      {
        '__typename': 'v2_ConstellationPhantom',
        'removalRequested': false,
        'id': _phantomId,
        'displayName': 'Anna Petrova',
        'emoji': null,
        'hasPrivateAvatar': false,
        'ownTagIds': [],
        'inviteState': 'none',
        'createdAt': _createdAt.toIso8601String(),
      },
    ],
    'anchorProjection': {
      '__typename': 'v2_ConstellationAnchorProjection',
      'revision': '6',
      'anchors': [
        for (final position in anchors)
          {
            '__typename': 'v2_ConstellationAnchor',
            'targetKind': 'PHANTOM',
            'targetId': _phantomId,
            'xUnits': position.xUnits,
            'yUnits': position.yUnits,
            'coordinateSpaceVersion': position.coordinateSpaceVersion,
            'revision': '6',
            'placedAt': _createdAt.toIso8601String(),
          },
      ],
      'pinnedPeers': [],
      'pinnedRequests': [],
      'supportPeers': [],
      'supportEdges': [],
      'serverFilteredBeaconIds': [],
      'serverFilteredBeaconCount': 0,
    },
  },
};

Map<String, dynamic> _wireApply(ConstellationAnchorPosition position) => {
  'constellationAnchorsApply': {
    '__typename': 'v2_ConstellationAnchorsApplyResult',
    'beforeRevision': '6',
    'afterRevision': '7',
    'results': [
      {
        '__typename': 'v2_ConstellationAnchorOpResult',
        'clientOpId': _phantomId,
        'status': 'OK',
        'resultingTargetRevision': '7',
        'anchor': {
          '__typename': 'v2_ConstellationAnchor',
          'targetKind': 'PHANTOM',
          'targetId': _phantomId,
          'xUnits': position.xUnits,
          'yUnits': position.yUnits,
          'coordinateSpaceVersion': position.coordinateSpaceVersion,
          'revision': '7',
          'placedAt': _createdAt.toIso8601String(),
        },
        'replayed': false,
      },
    ],
  },
};
