import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura_root/domain/constellation/constellation_rearrange_layout_jobs.dart';
import 'package:tentura_root/domain/constellation/constellation_rearrange_tag_areas.dart';

import 'field_arrange_pg_fixture.dart';

Future<FieldPositions> clientTagWrites(
  FieldArrangeFixture field, {
  bool twoTags = false,
}) async {
  final owner = field.owner;
  final tags = field.tags;
  if (twoTags) {
    // Direct neighbours are seated around the ego in ID order. The first
    // circle's opposite pairs cancel, and the second circle's opposite pair
    // leaves its exclusive member due east. Both centres land at (1, 0) v1.
    final ids = [for (var i = 0; i < 6; i++) await field.peer()]..sort();
    await field.circleWithMembers([ids[1], ids[2], ids[4], ids[5]]);
    await field.circleWithMembers([ids[0], ids[1], ids[3]]);
  } else {
    final first = await field.circle(4);
    final second = await field.circle(2);
    await field.circle(3);
    final shared = tags[first]!.first;
    tags[second]!.add(shared);
    await field.people.tagUser(owner, second, shared);
  }
  final peers = tags.values.expand((members) => members).toSet();
  final all = {owner, ...peers};
  final ConstellationPlacedLayoutInput input = (
    egoId: owner,
    paths: resolveConstellationPaths(
      egoId: owner,
      visiblePeerIds: all,
      holderIds: all,
      edges: [for (final id in peers) (src: owner, dst: id, tier: 1)],
    ),
    automaticKeptPeerIds: peers,
    pinnedPersonIds: {},
    pinnedRequestIds: {},
    supportPersonIds: {},
    anchorByNodeId: {},
    priorHints: null,
    nodeSizes: {
      for (final id in all) id: (width: 64, height: 64),
    },
    satelliteRequestIdsByAuthor: {},
    requestAuthorById: {},
    egoOwnRequestIds: {},
    spacing: 16,
    maxHops: 3,
    viewportClass: ConstellationViewportClass.expanded,
    footprints: {},
    rearrangeOwnTagPeopleByTagId: tags,
    rearrangeTagMagnetsByTagId: {},
  );
  final job = ConstellationRearrangeAllLayoutJob(input)..start();
  while (!job.step(128)) {}
  // The client converts the completed job's pinned writes to v1 units.
  final outcome = job.completeOutcome();
  final writes = outcome.pinned;
  // With exactly two tags the client refines the staged positions. For
  // three tags the completed writes must also match raw tag-area staging.
  if (!twoTags) {
    final staged = constellationRearrangeTagAreaPositions(
      input: input,
      freeLayout: outcome.looseLayout,
    );
    expectFieldPositions(writes, staged);
  }
  expect(writes.keys, unorderedEquals(peers));
  return writes.map((id, p) {
    final anchor = constellationPointToV1Anchor(p);
    return MapEntry(id, (x: anchor.xUnits, y: anchor.yUnits));
  });
}
