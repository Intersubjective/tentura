import 'dart:isolate';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura_root/domain/constellation/constellation_rearrange_all.dart'
    as rearrange;

/// The server consumes the public entry point, not the staging libraries.
void runRearrangementFixture(
  SendPort reply,
  ConstellationPoint Function(ConstellationPoint) clampToDragBounds,
) {
  const automatic = {'ana', 'bo', 'cy'};
  const pinned = {'pat'};
  const people = {'ego', ...automatic, ...pinned};
  final ConstellationPlacedLayoutInput input = (
    egoId: 'ego',
    paths: resolveConstellationPaths(
      egoId: 'ego',
      visiblePeerIds: people,
      holderIds: people,
      edges: [
        for (final id in {...automatic, ...pinned})
          (src: 'ego', dst: id, tier: 1),
      ],
    ),
    automaticKeptPeerIds: automatic,
    pinnedPersonIds: pinned,
    pinnedRequestIds: {},
    supportPersonIds: {},
    anchorByNodeId: {
      'pat': const ConstellationAnchorPosition(
        xUnits: 3,
        yUnits: -2,
        coordinateSpaceVersion: 1,
      ),
    },
    priorHints: null,
    nodeSizes: {for (final id in people) id: (width: 64, height: 64)},
    satelliteRequestIdsByAuthor: {},
    requestAuthorById: {},
    egoOwnRequestIds: {},
    spacing: 16,
    maxHops: 3,
    viewportClass: ConstellationViewportClass.expanded,
    footprints: {},
    rearrangeOwnTagPeopleByTagId: {
      'friends': {'ana', 'bo'},
    },
    rearrangeTagMagnetsByTagId: {},
  );
  final result = rearrange.computeConstellationRearrangeAll(input);
  final again = rearrange.computeConstellationRearrangeAll(input);

  // Records cannot cross a spawnUri boundary. Keep both coordinates exact.
  Map<String, List<double>> positions(ConstellationLayout layout) => {
    for (final entry in layout.positions.entries)
      entry.key: [entry.value.x, entry.value.y],
  };
  reply.send({
    'positions': positions(result.layout),
    'again': positions(again.layout),
    'pinned': result.pinned.keys.toList(),
    'outOfBounds': [
      for (final entry in result.pinned.entries)
        if (entry.value != clampToDragBounds(entry.value)) entry.key,
    ],
    'tags': result.tagCentres.keys.toList(),
  });
}
