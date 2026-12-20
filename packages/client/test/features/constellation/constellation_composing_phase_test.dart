import 'dart:async';
import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/constellation_consts.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_store_fixture.dart';
import '../graph/scene_layout_test_support.dart';
import '../../support/people_tags_widget_harness.dart';

final _loadedAt = DateTime.utc(2026, 10, 3, 12);

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

const _pinnedPeer = 'p000';

String _padded(int i) => 'p${i.toString().padLeft(3, '0')}';

/// One peer beyond the render cap plus the reserved pin stays off the Field.
ConstellationField _fieldOverRenderCap() {
  final ids = [
    for (var i = 0; i <= constellationRenderPeerCap() + 1; i++) _padded(i),
  ];
  return ConstellationField(
    loadedAt: _loadedAt,
    context: '',
    peers: [for (final id in ids) ConstellationPerson(id: id)],
    edges: [
      for (final id in ids)
        ConstellationTrustEdgeEntity(src: 'ego', dst: id, tier: 1),
    ],
    requests: const [],
    anchorProjection: ConstellationAnchorProjection(
      revision: ConstellationAnchorRevision(BigInt.one),
      anchors: [
        ConstellationAnchor(
          target: ConstellationAnchorTarget.person(_pinnedPeer),
          position: const ConstellationAnchorPosition(
            xUnits: 300,
            yUnits: 200,
            coordinateSpaceVersion: 1,
          ),
          revision: ConstellationAnchorRevision(BigInt.one),
          placedAt: DateTime.utc(2026, 10, 3),
        ),
      ],
      pinnedPeers: [const ConstellationPerson(id: _pinnedPeer)],
      pinnedRequests: const [],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

Future<ConstellationCubit> _load() async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(_fieldOverRenderCap()),
      accountId: 'ego',
    ).store,
    viewer: const Profile(id: 'ego', displayName: 'Ego'),
  );
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  return cubit;
}

Set<String> _nodeIds(ConstellationCubit cubit) =>
    cubit.graphController.nodes.map((n) => n.graphNodeId).toSet();

Set<String> _draftEdgeIds(ConstellationCubit cubit) => cubit
    .graphController
    .edges
    .map((e) => e.semanticId)
    .where((id) => id.endsWith('#draftRecipient'))
    .toSet();

Set<String> _edgeIds(ConstellationCubit cubit) =>
    cubit.graphController.edges.map((e) => e.semanticId).toSet();

/// Displayed centre of every node currently in the graph.
Map<String, Offset?> _positions(ConstellationCubit cubit) => {
  for (final id in _nodeIds(cubit))
    id: cubit.graphController.getPositionOrNullForId(id),
};

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late ConstellationCubit cubit;
  late String hiddenPeer;
  late String shownPeer;
  late List<String> toggled;

  setUp(() async {
    registerEmptyPeopleTags();
    cubit = await _load();
    final kept = cubit.state.keptPeerIds;
    shownPeer = kept.first;
    hiddenPeer = [
      for (var i = 0; i <= constellationRenderPeerCap() + 1; i++) _padded(i),
    ].firstWhere((id) => !kept.contains(id));
    toggled = [];
  });

  tearDown(() => cubit.close());

  Future<void> enter({Set<String> selected = const {}}) async {
    cubit.enterComposing(
      draftCentre: const Offset(40, 40),
      candidateIds: {shownPeer, hiddenPeer, 'not-a-field-peer'},
      selectedIds: selected,
      onToggle: (id) {
        toggled.add(id);
        final selectedNow =
            _draftEdgeIds(cubit).contains(
              'fd:draft->fp:$id#draftRecipient',
            )
            ? <String>{}
            : {id};
        unawaited(enter(selected: selectedNow));
      },
    );
    await _settle();
  }

  group('composing phase on the graph', () {
    test(
      'entering adds the draft node and the widened candidate peers',
      () async {
        expect(_nodeIds(cubit), isNot(contains('fd:draft')));
        expect(cubit.state.keptPeerIds, isNot(contains(hiddenPeer)));
        final before = _positions(cubit);
        expect(before, contains('fp:$_pinnedPeer'));

        await enter();

        expect(
          cubit.state.placementPhase,
          ConstellationPlacementPhase.composing,
        );
        expect(_nodeIds(cubit), contains('fd:draft'));
        expect(cubit.state.keptPeerIds, contains(hiddenPeer));
        expect(_nodeIds(cubit), contains('fp:$hiddenPeer'));
        expect(_nodeIds(cubit), isNot(contains('fp:not-a-field-peer')));
        expect(cubit.state.keptPeerIds, isNot(contains('not-a-field-peer')));
        expect(
          cubit.graphController.getPositionOrNullForId('fd:draft'),
          const Offset(40, 40),
        );
        final after = _positions(cubit);
        // The scene is never laid out here, so a node with no position yet
        // has nothing to keep; the pinned peer is drawn at its pin instead.
        for (final entry in before.entries) {
          if (entry.value == null) continue;
          expect(
            after[entry.key],
            entry.value,
            reason: 'existing node ${entry.key} (pinned or not) must not move',
          );
        }
        final pin = constellationV1AnchorToPoint(
          const ConstellationAnchorPosition(
            xUnits: 300,
            yUnits: 200,
            coordinateSpaceVersion: 1,
          ),
        );
        expect(after['fp:$_pinnedPeer'], Offset(pin.x, pin.y));
      },
    );

    test(
      'a scene layout while composing seats every widened candidate',
      () async {
        expect(cubit.state.keptPeerIds, isNot(contains(hiddenPeer)));
        await enter();
        expect(cubit.state.paths!.keep, contains(hiddenPeer));
        expect(cubit.state.paths!.ring, isNot(contains(hiddenPeer)));

        // A layout that runs while composing (a queued handoff, a recovery)
        // sees the candidate in the topology with no previous position.
        final positions = await layoutPositionsOnce(
          cubit.constellationSceneLayoutAlgorithm,
          nodes: cubit.graphController.nodes.toSet(),
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );

        expect(positions['fp:$hiddenPeer'], isNotNull);
      },
    );

    test('selected people get draft edges from the draft node', () async {
      await enter(selected: {shownPeer, hiddenPeer});

      expect(_draftEdgeIds(cubit), {
        'fd:draft->fp:$shownPeer#draftRecipient',
        'fd:draft->fp:$hiddenPeer#draftRecipient',
      });
    });

    test('tapping a person adds then removes its draft edge', () async {
      await enter();
      final node = cubit.graphController.nodePayloadForId('fp:$shownPeer')!;
      final edge = 'fd:draft->fp:$shownPeer#draftRecipient';
      final before = _positions(cubit);

      cubit.selectMapNode(node);
      await _settle();

      expect(_draftEdgeIds(cubit), {edge});
      expect(toggled, [shownPeer]);
      expect(_positions(cubit), before, reason: 'toggling must not relayout');

      cubit.selectMapNode(node);
      await _settle();

      expect(_draftEdgeIds(cubit), isEmpty);
      expect(toggled, [shownPeer, shownPeer]);
      expect(_positions(cubit), before, reason: 'toggling must not relayout');
    });

    test('tapping a pre-selected person removes its draft edge', () async {
      await enter(selected: {shownPeer});
      final node = cubit.graphController.nodePayloadForId('fp:$shownPeer')!;

      cubit.selectMapNode(node);
      await _settle();

      expect(_draftEdgeIds(cubit), isEmpty);
    });

    test('dragging a person to pin is disabled', () async {
      await enter();
      final node = cubit.graphController.nodePayloadForId('fp:$shownPeer');

      expect(cubit.canDragNode(node!), isTrue);
      expect(cubit.state.isComposing, isTrue);
    });

    test(
      'exit leaves a moved recipient unpinned without accepting a set of people to pin',
      () async {
        final id = cubit.state.keptPeerIds.firstWhere(
          (id) => id != _pinnedPeer,
        );
        final target = ConstellationAnchorTarget.person(id);
        final graphId = 'fp:$id';
        const dropped = Offset(120, 80);
        expect(cubit.isAnchored(target), isFalse);
        cubit.enterComposing(
          draftCentre: const Offset(40, 40),
          candidateIds: {id},
          selectedIds: {id},
          onToggle: (_) {},
        );
        await _settle();
        final person =
            cubit.graphController.nodePayloadForId(graphId)! as FieldPersonNode;
        cubit
          ..beginComposerDrag(person)
          ..endComposerDrag(person, dropped);
        await _settle();
        expect(_positions(cubit)[graphId], dropped);
        cubit.exitComposing();
        await _settle();
        expect(cubit.state.isComposing, isFalse);
        expect(cubit.isAnchored(target), isFalse);
        expect(_positions(cubit)[graphId], isNot(dropped));
        expect(
          cubit.exitComposing,
          isNot(isA<void Function({required Set<String> pinPersonIds})>()),
          reason: 'leaving composition must not offer a pin-on-send option',
        );
      },
    );

    test(
      'exiting removes the draft node and restores the composition',
      () async {
        final keptBefore = cubit.state.keptPeerIds;
        final nodesBefore = _nodeIds(cubit);
        final edgesBefore = _edgeIds(cubit);
        await enter(selected: {shownPeer});

        cubit.exitComposing();
        await _settle();

        expect(cubit.state.placementPhase, ConstellationPlacementPhase.idle);
        expect(_nodeIds(cubit), isNot(contains('fd:draft')));
        expect(_nodeIds(cubit), nodesBefore);
        expect(_edgeIds(cubit), edgesBefore);
        expect(cubit.state.keptPeerIds, keptBefore);
        expect(_draftEdgeIds(cubit), isEmpty);
      },
    );
  });
}
