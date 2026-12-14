import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/constellation_rearrange_layout_jobs.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';

void main() {
  test(
    'Rearrange by tags fits distinct anchors near opposite Field corners',
    () {
      final groups = {
        for (final tag in ['northwest', 'southeast'])
          tag: {for (var i = 0; i < 49; i++) '$tag-$i'},
      };
      final peers = groups.values.expand((members) => members).toSet();
      final all = {'ego', ...peers};
      const offset = 39.75 * kConstellationRingUnitPixels;
      final job = ConstellationRearrangeAllLayoutJob((
        egoId: 'ego',
        paths: resolveConstellationPaths(
          egoId: 'ego',
          visiblePeerIds: all,
          holderIds: all,
          edges: [for (final id in peers) (src: 'ego', dst: id, tier: 1)],
        ),
        automaticKeptPeerIds: peers,
        pinnedPersonIds: {},
        pinnedRequestIds: {},
        supportPersonIds: {},
        anchorByNodeId: {},
        priorHints: null,
        nodeSizes: {for (final id in all) id: (width: 64, height: 64)},
        satelliteRequestIdsByAuthor: {},
        requestAuthorById: {},
        egoOwnRequestIds: {},
        spacing: 16,
        maxHops: 3,
        viewportClass: ConstellationViewportClass.expanded,
        footprints: {},
        rearrangeOwnTagPeopleByTagId: groups,
        rearrangeTagMagnetsByTagId: const {
          'northwest': (
            x: kConstellationCanvasCentre - offset,
            y: kConstellationCanvasCentre - offset,
          ),
          'southeast': (
            x: kConstellationCanvasCentre + offset,
            y: kConstellationCanvasCentre + offset,
          ),
        },
      ))..start();
      while (!job.step(128)) {}
      final writes = job.completeOutcome().pinned;
      expect(writes.keys, unorderedEquals(peers));
      expect(writes.values.toSet(), hasLength(peers.length));
      for (final MapEntry(key: id, value: point) in writes.entries) {
        final anchor = constellationPointToV1Anchor(point);
        final corner = id.startsWith('northwest')
            ? inInclusiveRange(-40, -38)
            : inInclusiveRange(38, 40);
        expect(anchor.xUnits, corner, reason: id);
        expect(anchor.yUnits, corner, reason: id);
      }
    },
  );
}
