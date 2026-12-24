import 'package:meta/meta.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'entity/constellation_field.dart';

export 'package:tentura_root/domain/constellation/constellation_drag_cluster.dart';

/// Units epsilon for "anchor adopted at intended position" after recovery.
const kConstellationAnchorAdoptEpsilonUnits = 1e-4;

/// Pinned vs unpinned satellites (Requests and Posts) of one author from
/// field/overlay.
@immutable
final class ConstellationAuthorSatellites {
  const ConstellationAuthorSatellites({
    required this.pinnedIds,
    required this.unpinnedIds,
  });

  final Set<String> pinnedIds;
  final Set<String> unpinnedIds;

  Set<String> get allIds => {...pinnedIds, ...unpinnedIds};
}

/// Partitions an author's Requests and Posts using field + overlay rows and
/// pinned ids: a Request is pinned when [pinnedBeaconIds] holds it, a Post
/// when [pinnedPostIds] does (the Posts the field draws at their pin).
///
/// Does **not** use layout-visible maps — dormant/filter-hidden pins stay in
/// `pinnedIds` when present in [pinnedBeaconIds] even if not drawn.
ConstellationAuthorSatellites constellationAuthorSatellites({
  required String authorId,
  required Iterable<ConstellationRequest> fieldRequests,
  required Iterable<ConstellationRequest> overlayPinnedRequests,
  required Set<String> pinnedBeaconIds,
  Iterable<ConstellationPost> fieldPosts = const [],
  Set<String> pinnedPostIds = const {},
}) {
  final requestIds = <String>{
    for (final request in fieldRequests)
      if (request.authorId == authorId) request.id,
    for (final request in overlayPinnedRequests)
      if (request.authorId == authorId) request.id,
  };
  final pinned = <String>{};
  final unpinned = <String>{};
  for (final id in requestIds) {
    if (pinnedBeaconIds.contains(id)) {
      pinned.add(id);
    } else {
      unpinned.add(id);
    }
  }
  for (final post in fieldPosts) {
    if (post.authorId != authorId || requestIds.contains(post.id)) {
      continue;
    }
    if (pinnedPostIds.contains(post.id)) {
      pinned.add(post.id);
    } else {
      unpinned.add(post.id);
    }
  }
  return ConstellationAuthorSatellites(
    pinnedIds: pinned,
    unpinnedIds: unpinned,
  );
}

/// Beacon ids among [anchors] that are Request pins.
Set<String> constellationPinnedBeaconIds(
  Iterable<ConstellationAnchor> anchors,
) => {
  for (final anchor in anchors)
    if (anchor.target.kind == ConstellationAnchorTargetKind.beacon)
      anchor.target.id,
};

/// True when [anchors] holds [target] within [epsilon] of [intended].
bool constellationAnchorAdoptedAt({
  required Iterable<ConstellationAnchor> anchors,
  required ConstellationAnchorTarget target,
  required ConstellationAnchorPosition intended,
  double epsilon = kConstellationAnchorAdoptEpsilonUnits,
}) {
  for (final anchor in anchors) {
    if (anchor.target != target) {
      continue;
    }
    return (anchor.position.xUnits - intended.xUnits).abs() <= epsilon &&
        (anchor.position.yUnits - intended.yUnits).abs() <= epsilon;
  }
  return false;
}
