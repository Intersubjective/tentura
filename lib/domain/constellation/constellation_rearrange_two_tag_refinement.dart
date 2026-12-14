import 'dart:math' as math;

import 'constellation_drag_cluster.dart';
import 'constellation_geometry.dart';
import 'constellation_rearrange_tag_areas.dart';

/// Segment snap + membership pull for exactly two own tags (see #1040).
/// Checkpoints match other rearrange jobs for bounded work.
Iterable<void> constellationRearrangeTwoTagRefinementSteps({
  required ConstellationPlacedLayoutInput input,
  required Map<String, ConstellationPoint> tagCentres,
  required ConstellationRearrangeTagStaging staging,
  required Map<String, ConstellationPoint> pinned,
  required ConstellationLayout layout,
  required void Function(ConstellationLayout) onComplete,
}) sync* {
  final tagArea = staging.areaPositions;
  final ownTagIds =
      input.rearrangeOwnTagPeopleByTagId.keys
          .where((k) => !k.startsWith('auto:'))
          .toList()
        ..sort();
  if (ownTagIds.length != 2 || tagCentres.length != 2 || tagArea.isEmpty) {
    onComplete(layout);
    return;
  }
  final t0 = ownTagIds[0];
  final t1 = ownTagIds[1];
  final a = tagCentres[t0];
  final b = tagCentres[t1];
  final set0 = input.rearrangeOwnTagPeopleByTagId[t0];
  final set1 = input.rearrangeOwnTagPeopleByTagId[t1];
  if (a == null || b == null || set0 == null || set1 == null) {
    onComplete(layout);
    return;
  }
  final personTags = <String, Set<String>>{};
  for (final id in set0) {
    personTags.putIfAbsent(id, () => {}).add(t0);
    yield null;
  }
  for (final id in set1) {
    personTags.putIfAbsent(id, () => {}).add(t1);
    yield null;
  }

  final nextPositions = Map<String, ConstellationPoint>.from(layout.positions);

  final both = set0.intersection(set1);
  final occupied = <ConstellationPoint>{
    for (final entry in pinned.entries)
      if (!both.contains(entry.key)) entry.value,
  };
  final sharedIds = both.toList()..sort();
  for (final id in sharedIds) {
    final current = nextPositions[id];
    if (current == null) continue;
    final onSeg = _nearestPointOnSegmentRefinement(current, a, b);
    var snapped = constellationClampToDragBounds(
      onSeg,
      size: input.nodeSizes[id] ?? (width: 64, height: 64),
    );
    // A projection onto an endpoint can land directly on the member
    // seated at that tag's centre. Keep shared members on the segment.
    if (occupied.contains(snapped)) {
      for (var i = 1; i <= both.length; i++) {
        final t = i / (both.length + 1);
        final candidate = constellationClampToDragBounds(
          (x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)),
          size: input.nodeSizes[id] ?? (width: 64, height: 64),
        );
        if (!occupied.contains(candidate)) {
          snapped = candidate;
          break;
        }
        yield null;
      }
    }
    occupied.add(snapped);
    nextPositions[id] = snapped;
    if (pinned.containsKey(id)) {
      pinned[id] = snapped;
    }
    yield null;
  }

  for (final MapEntry(:key, :value) in personTags.entries) {
    if (value.length != 1) continue;
    final tagId = value.first;
    final otherId = tagId == t0 ? t1 : t0;
    final cOwn = tagCentres[tagId];
    final cOth = tagCentres[otherId];
    if (cOwn == null || cOth == null) continue;
    // The automatic layout can reseat tightly fitted cells near the ego.
    // Refine the staged anchor, not that fallback, so the cluster stays intact.
    final start = pinned[key] ?? nextPositions[key];
    if (start == null) continue;
    var p = start;
    double dist2(ConstellationPoint u, ConstellationPoint v) {
      final dx = u.x - v.x;
      final dy = u.y - v.y;
      return dx * dx + dy * dy;
    }

    for (var i = 0; i < 24 && dist2(p, cOwn) >= dist2(p, cOth); i++) {
      p = (
        x: p.x + 0.22 * (cOwn.x - p.x),
        y: p.y + 0.22 * (cOwn.y - p.y),
      );
      p = constellationClampToDragBounds(
        p,
        size: input.nodeSizes[key] ?? (width: 64, height: 64),
      );
      yield null;
    }
    nextPositions[key] = p;
    if (pinned.containsKey(key)) {
      pinned[key] = p;
    }
    yield null;
  }

  // A collapsed segment has no spare point, and the membership pulls can
  // also converge from different grid slots. Reserve every preferred anchor
  // before moving any duplicate, so a fallback never displaces a unique one.
  final exclusiveIds =
      personTags.keys.where((id) => !both.contains(id)).toList()..sort();
  final claimed = <ConstellationPoint>{};
  occupied.clear();
  for (final MapEntry(:key, :value) in pinned.entries) {
    occupied.add(value);
    if (!personTags.containsKey(key)) claimed.add(value);
    yield null;
  }
  for (final id in [...sharedIds, ...exclusiveIds]) {
    final point = pinned[id];
    if (point == null || claimed.add(point)) {
      yield null;
      continue;
    }
    final size = input.nodeSizes[id] ?? (width: 64.0, height: 64.0);
    final cell = math.max(
      1,
      math.max(size.width, size.height) + input.spacing,
    );
    // Search nearby cell perimeters, keeping the same drag bounds as staging.
    var placed = false;
    search:
    for (var r = 1; r * cell <= kConstellationCanvasExtent; r++) {
      for (var dx = -r; dx <= r; dx++) {
        final step = dx.abs() == r ? 1 : 2 * r;
        for (var dy = -r; dy <= r; dy += step) {
          final candidate = (x: point.x + dx * cell, y: point.y + dy * cell);
          yield null;
          if (occupied.contains(candidate) ||
              constellationClampToDragBounds(candidate, size: size) !=
                  candidate) {
            continue;
          }
          occupied.add(candidate);
          pinned[id] = nextPositions[id] = candidate;
          placed = true;
          break search;
        }
      }
    }
    if (!placed) throw StateError('No free cell for $id');
  }

  onComplete((positions: nextPositions, ring: layout.ring));
}

ConstellationLayout applyConstellationRearrangeTwoTagRefinement({
  required ConstellationPlacedLayoutInput input,
  required Map<String, ConstellationPoint> tagCentres,
  required ConstellationRearrangeTagStaging staging,
  required Map<String, ConstellationPoint> pinned,
  required ConstellationLayout layout,
}) {
  ConstellationLayout? out;
  for (final _ in constellationRearrangeTwoTagRefinementSteps(
    input: input,
    tagCentres: tagCentres,
    staging: staging,
    pinned: pinned,
    layout: layout,
    onComplete: (l) => out = l,
  )) {}
  return out ?? layout;
}

ConstellationPoint _nearestPointOnSegmentRefinement(
  ConstellationPoint p,
  ConstellationPoint a,
  ConstellationPoint b,
) {
  final abx = b.x - a.x;
  final aby = b.y - a.y;
  final apx = p.x - a.x;
  final apy = p.y - a.y;
  final ab2 = abx * abx + aby * aby;
  final t = ab2 < 1e-12 ? 0.0 : ((apx * abx + apy * aby) / ab2).clamp(0.0, 1.0);
  return (
    x: a.x + t * abx,
    y: a.y + t * aby,
  );
}
