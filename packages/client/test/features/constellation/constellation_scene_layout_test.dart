import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/util/graph_scene_ids.dart';
import 'package:tentura/features/graph/ui/util/tentura_layout_algorithms.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';

import '../graph/scene_layout_test_support.dart';

void main() {
  const egoId = 'ego';
  final paths = resolveConstellationPaths(
    egoId: egoId,
    visiblePeerIds: const {'peer-a'},
    holderIds: {egoId, 'peer-a'},
    edges: const [],
  );

  final algorithm = ConstellationSceneLayoutAlgorithm(
    egoId: egoId,
    paths: paths,
    keptPeerIds: const {'peer-a'},
    maxHops: 3,
    visibleRequestsByAuthor: const {},
    egoOwnRequestIds: const {},
  );

  final egoNode = FieldPersonNode(
    person: Profile(id: egoId, displayName: 'Ego'),
    ring: 0,
    isKept: true,
  );
  final peerNode = FieldPersonNode(
    person: Profile(id: 'peer-a', displayName: 'Peer'),
    ring: 1,
    isKept: true,
  );

  group('ConstellationSceneLayoutAlgorithm', () {
    test('emits terminal id-keyed positions', () async {
      final positions = await layoutPositionsOnce(
        algorithm,
        nodes: {egoNode, peerNode},
        edges: const {},
        canvasSize: const Size(4200, 4200),
      );
      expect(positions[tenturaGraphNodeId(egoNode)], isNotNull);
      expect(positions[tenturaGraphNodeId(peerNode)], isNotNull);
    });

    test(
      'a layout while composing positions every requested node, the draft '
      'included, so the frame protocol accepts it',
      () async {
        const draft = FieldDraftNode();
        final request = sceneLayoutRequest(
          nodes: {egoNode, peerNode, draft},
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );
        final frame = await algorithm.layout(request).first;
        expect(frame.positions.keys.toSet(), request.nodeIds);
        expect(
          GraphLayoutFrameIngress(request).classify(frame),
          GraphLayoutFrameDisposition.accepted,
        );
      },
    );

    test('a kept person on no trust path still gets a layout seat', () async {
      // A composer candidate (or a member kept after its Request closed) is
      // kept and drawn but neither a path holder nor a holder's ancestor.
      final loosePaths = resolveConstellationPaths(
        egoId: egoId,
        visiblePeerIds: const {'peer-a', 'loose'},
        holderIds: {egoId, 'peer-a'},
        edges: const [],
      );
      expect(loosePaths.keep.union(loosePaths.ring), isNot(contains('loose')));
      final looseAlgorithm = ConstellationSceneLayoutAlgorithm(
        egoId: egoId,
        paths: loosePaths,
        keptPeerIds: const {'peer-a', 'loose'},
        maxHops: 3,
        visibleRequestsByAuthor: const {},
        egoOwnRequestIds: const {},
      );
      const looseNode = FieldPersonNode(
        person: Profile(id: 'loose', displayName: 'Loose'),
        ring: 3,
        isKept: false,
      );
      final positions = await layoutPositionsOnce(
        looseAlgorithm,
        nodes: {egoNode, peerNode, looseNode},
        edges: const {},
        canvasSize: const Size(4200, 4200),
      );
      final loose = positions[tenturaGraphNodeId(looseNode)];
      expect(loose, isNotNull);
      expect(loose, isNot(positions[tenturaGraphNodeId(egoNode)]));
      expect(loose, isNot(positions[tenturaGraphNodeId(peerNode)]));
    });

    test('payload refresh keeps positions when topology unchanged', () async {
      final first = await layoutPositionsOnce(
        algorithm,
        nodes: {egoNode, peerNode},
        edges: const {},
        canvasSize: const Size(4200, 4200),
      );
      final refreshedPeer = FieldPersonNode(
        person: Profile(id: 'peer-a', displayName: 'Peer renamed'),
        ring: 1,
        isKept: true,
      );
      final previous = sceneLayoutFromPositions(first);
      final second = await layoutPositionsOnce(
        algorithm,
        nodes: {egoNode, refreshedPeer},
        edges: const {},
        previous: previous,
        canvasSize: const Size(4200, 4200),
      );
      expect(
        second[tenturaGraphNodeId(refreshedPeer)],
        first[tenturaGraphNodeId(peerNode)],
      );
    });

    test('forgetPriorHintNodeIds participates in equality', () {
      final withForget = ConstellationSceneLayoutAlgorithm(
        egoId: egoId,
        paths: paths,
        keptPeerIds: const {'peer-a'},
        maxHops: 3,
        visibleRequestsByAuthor: const {},
        egoOwnRequestIds: const {},
        forgetPriorHintNodeIds: const {'peer-a'},
      );
      expect(withForget, isNot(equals(algorithm)));
      expect(
        withForget,
        equals(
          ConstellationSceneLayoutAlgorithm(
            egoId: egoId,
            paths: paths,
            keptPeerIds: const {'peer-a'},
            maxHops: 3,
            visibleRequestsByAuthor: const {},
            egoOwnRequestIds: const {},
            forgetPriorHintNodeIds: const {'peer-a'},
          ),
        ),
      );
    });

    test('forgetPriorHintNodeIds skips previous-position inertia', () async {
      final first = await layoutPositionsOnce(
        algorithm,
        nodes: {egoNode, peerNode},
        edges: const {},
        canvasSize: const Size(4200, 4200),
      );
      final ignoring = ConstellationSceneLayoutAlgorithm(
        egoId: egoId,
        paths: paths,
        keptPeerIds: const {'peer-a'},
        maxHops: 3,
        visibleRequestsByAuthor: const {},
        egoOwnRequestIds: const {},
        forgetPriorHintNodeIds: const {'peer-a'},
      );
      final farPrevious = sceneLayoutFromPositions({
        tenturaGraphNodeId(egoNode): first[tenturaGraphNodeId(egoNode)]!,
        tenturaGraphNodeId(peerNode): ScenePoint(x: 6644, y: 6644),
      });
      final keptFar = await layoutPositionsOnce(
        algorithm,
        nodes: {egoNode, peerNode},
        edges: const {},
        previous: farPrevious,
        canvasSize: const Size(4200, 4200),
      );
      final forgotFar = await layoutPositionsOnce(
        ignoring,
        nodes: {egoNode, peerNode},
        edges: const {},
        previous: farPrevious,
        canvasSize: const Size(4200, 4200),
      );
      expect(keptFar[tenturaGraphNodeId(peerNode)]!.x, closeTo(6644, 1));
      expect(
        forgotFar[tenturaGraphNodeId(peerNode)]!.x,
        isNot(closeTo(6644, 1)),
      );
    });

    test(
      'forgotten prior centre seed reflows request near author, not ego',
      () async {
        final requestPaths = resolveConstellationPaths(
          egoId: egoId,
          visiblePeerIds: const {'peer-a'},
          holderIds: {egoId, 'peer-a'},
          edges: const [(src: egoId, dst: 'peer-a', tier: 1)],
        );
        final requestNode = FieldBeaconNode(
          request: const ConstellationRequest(
            id: 'req-1',
            authorId: 'peer-a',
            title: 'Need tools',
            status: 0,
          ),
        );
        final withRequest = ConstellationSceneLayoutAlgorithm(
          egoId: egoId,
          paths: requestPaths,
          keptPeerIds: const {'peer-a'},
          maxHops: 3,
          visibleRequestsByAuthor: const {
            'peer-a': ['req-1'],
          },
          egoOwnRequestIds: const {},
          forgetPriorHintNodeIds: const {'req-1'},
        );
        final baseline = await layoutPositionsOnce(
          withRequest,
          nodes: {egoNode, peerNode, requestNode},
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );
        final ego = baseline[tenturaGraphNodeId(egoNode)]!;
        final baselineRequest = baseline[tenturaGraphNodeId(requestNode)]!;
        expect(
          (Offset(baselineRequest.x, baselineRequest.y) - Offset(ego.x, ego.y))
              .distance,
          greaterThan(40),
          reason: 'baseline auto-layout must not seat request on ego',
        );
        final centreSeed = ScenePoint(x: ego.x, y: ego.y);
        final previous = sceneLayoutFromPositions({
          tenturaGraphNodeId(egoNode): ego,
          tenturaGraphNodeId(peerNode): baseline[tenturaGraphNodeId(peerNode)]!,
          tenturaGraphNodeId(requestNode): centreSeed,
        });
        final positions = await layoutPositionsOnce(
          withRequest,
          nodes: {egoNode, peerNode, requestNode},
          edges: const {},
          previous: previous,
          canvasSize: const Size(4200, 4200),
        );
        final author = positions[tenturaGraphNodeId(peerNode)]!;
        final request = positions[tenturaGraphNodeId(requestNode)]!;
        expect(
          (Offset(request.x, request.y) - Offset(ego.x, ego.y)).distance,
          greaterThan(40),
        );
        expect(
          (Offset(request.x, request.y) - Offset(author.x, author.y)).distance,
          lessThan(150),
        );
        expect(request.x, closeTo(baselineRequest.x, 1));
        expect(request.y, closeTo(baselineRequest.y, 1));
      },
    );

    test(
      'author-seat move invalidates satellite prior via satellite map '
      '(empty requestAuthorById)',
      () async {
        final requestPaths = resolveConstellationPaths(
          egoId: egoId,
          visiblePeerIds: const {'peer-a'},
          holderIds: {egoId, 'peer-a'},
          edges: const [(src: egoId, dst: 'peer-a', tier: 1)],
        );
        final requestNode = FieldBeaconNode(
          request: const ConstellationRequest(
            id: 'req-1',
            authorId: 'peer-a',
            title: 'Need tools',
            status: 0,
          ),
        );
        final farAuthorAnchor = ConstellationAnchorPosition(
          xUnits: 5,
          yUnits: 0,
          coordinateSpaceVersion: 1,
        );
        final withPinnedAuthor = ConstellationSceneLayoutAlgorithm(
          egoId: egoId,
          paths: requestPaths,
          keptPeerIds: const {'peer-a'},
          maxHops: 3,
          visibleRequestsByAuthor: const {
            'peer-a': ['req-1'],
          },
          egoOwnRequestIds: const {},
          pinnedPersonIds: const {'peer-a'},
          anchorByNodeId: {'peer-a': farAuthorAnchor},
        );
        final cold = await layoutPositionsOnce(
          withPinnedAuthor,
          nodes: {egoNode, peerNode, requestNode},
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );
        final ego = cold[tenturaGraphNodeId(egoNode)]!;
        final coldAuthor = cold[tenturaGraphNodeId(peerNode)]!;
        final coldRequest = cold[tenturaGraphNodeId(requestNode)]!;
        // Previous layout: author near ego, satellite at the old fan seat.
        final stalePrevious = sceneLayoutFromPositions({
          tenturaGraphNodeId(egoNode): ego,
          tenturaGraphNodeId(peerNode): ScenePoint(x: ego.x + 170, y: ego.y),
          tenturaGraphNodeId(requestNode): ScenePoint(
            x: ego.x + 170 + 56,
            y: ego.y,
          ),
        });
        final reflowed = await layoutPositionsOnce(
          withPinnedAuthor,
          nodes: {egoNode, peerNode, requestNode},
          edges: const {},
          previous: stalePrevious,
          canvasSize: const Size(4200, 4200),
        );
        final author = reflowed[tenturaGraphNodeId(peerNode)]!;
        final request = reflowed[tenturaGraphNodeId(requestNode)]!;
        expect(author.x, closeTo(coldAuthor.x, 1));
        expect(
          (Offset(request.x, request.y) - Offset(author.x, author.y)).distance,
          lessThan(150),
        );
        expect(
          request.x,
          isNot(closeTo(ego.x + 170 + 56, 1)),
          reason: 'stale prior satellite seat must not win after author move',
        );
        expect(request.x, closeTo(coldRequest.x, 1));
        expect(request.y, closeTo(coldRequest.y, 1));
      },
    );
  });

  group('shared placeholder layout', () {
    const sharedPhantomId = 'shared-peer';
    final sharedGraphId = FieldPhantomNode.graphIdFor(sharedPhantomId);

    final sharedPaths = resolveConstellationPaths(
      egoId: egoId,
      visiblePeerIds: const {'peer-a'},
      holderIds: {egoId, 'peer-a'},
      edges: const [(src: egoId, dst: 'peer-a', tier: 1)],
    );

    final sharedPhantomNode = FieldPhantomNode(
      phantom: SharedPhantom(
        id: sharedPhantomId,
        displayName: 'Not on Tentura yet',
        owner: (id: 'peer-a', displayName: 'Peer'),
        additionalVisibleOwners: const [],
        otherOwnerCount: 0,
      ),
    );

    test(
      'satellites beside a visible owner instead of the residual ring',
      () async {
        final layoutAlgorithm = ConstellationSceneLayoutAlgorithm(
          egoId: egoId,
          paths: sharedPaths,
          keptPeerIds: const {'peer-a'},
          maxHops: 3,
        visibleRequestsByAuthor: {
          'peer-a': [sharedGraphId],
        },
          egoOwnRequestIds: const {},
          requestAuthorById: {sharedGraphId: 'peer-a'},
        );
        final positions = await layoutPositionsOnce(
          layoutAlgorithm,
          nodes: {egoNode, peerNode, sharedPhantomNode},
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );
        final ego = positions[tenturaGraphNodeId(egoNode)]!;
        final peer = positions[tenturaGraphNodeId(peerNode)]!;
        final shared = positions[tenturaGraphNodeId(sharedPhantomNode)]!;
        expect(
          (Offset(shared.x, shared.y) - Offset(peer.x, peer.y)).distance,
          lessThan(120),
          reason: 'shared placeholder should fan from its visible owner',
        );
        expect(
          (Offset(shared.x, shared.y) - Offset(ego.x, ego.y)).distance,
          greaterThan(
            (Offset(peer.x, peer.y) - Offset(ego.x, ego.y)).distance,
          ),
          reason: 'should not sit on the residual ring centred on ego',
        );
      },
    );

    test(
      'shared placeholders without a visible owner keep residual-ring seating',
      () async {
        final orphanGraphId = FieldPhantomNode.graphIdFor('orphan-shared');
        final orphanNode = FieldPhantomNode(
          phantom: SharedPhantom(
            id: 'orphan-shared',
            displayName: 'Distant entry',
            owner: (id: 'missing-owner', displayName: 'Gone'),
            additionalVisibleOwners: const [],
            otherOwnerCount: 0,
          ),
        );
        final ringAlgorithm = ConstellationSceneLayoutAlgorithm(
          egoId: egoId,
          paths: sharedPaths,
          keptPeerIds: {'peer-a', orphanGraphId},
          maxHops: 3,
          visibleRequestsByAuthor: const {},
          egoOwnRequestIds: const {},
        );
        final positions = await layoutPositionsOnce(
          ringAlgorithm,
          nodes: {egoNode, peerNode, orphanNode},
          edges: const {},
          canvasSize: const Size(4200, 4200),
        );
        final ego = positions[tenturaGraphNodeId(egoNode)]!;
        final peer = positions[tenturaGraphNodeId(peerNode)]!;
        final orphan = positions[tenturaGraphNodeId(orphanNode)]!;
        expect(
          (Offset(orphan.x, orphan.y) - Offset(peer.x, peer.y)).distance,
          greaterThan(200),
          reason: 'owner not on the field → residual ring, not beside peer',
        );
        expect(
          (Offset(orphan.x, orphan.y) - Offset(ego.x, ego.y)).distance,
          greaterThan(
            (Offset(peer.x, peer.y) - Offset(ego.x, ego.y)).distance + 80,
          ),
          reason: 'residual ring sits outside trust-tree peers',
        );
      },
    );
  });

  group('constellation graph reconciliation', () {
    test('reconcileTopology preserves camera and replaces payload by id', () {
      final controller = testGraphController();
      final edge = EdgeDetails(
        source: egoNode,
        destination: peerNode,
        color: const Color(0),
        strokeWidth: 1,
      );
      controller.reconcileTopology(
        {egoNode, peerNode},
        {edge},
        requestLayout: false,
        layoutOnTopologyChange: false,
      );
      expect(controller.nodes.length, 2);

      final refreshedPeer = FieldPersonNode(
        person: Profile(id: 'peer-a', displayName: 'Renamed'),
        ring: 1,
        isKept: true,
      );
      controller.reconcileTopology(
        {egoNode, refreshedPeer},
        {edge},
        requestLayout: false,
        layoutOnTopologyChange: false,
      );
      final peer =
          controller.nodes.singleWhere((n) => n.id == 'peer-a')
              as FieldPersonNode;
      expect(peer.person.displayName, 'Renamed');
    });
  });
}
