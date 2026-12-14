import 'dart:math' as math;

import 'constellation_layout.dart';

/// Fit an entire grid before the drag bounds can collapse its outer cells.
/// Keep the centre fixed unless it lies on the boundary itself.
Map<String, ConstellationPoint> fitConstellationCluster(
  Map<String, ConstellationPoint> points,
  ConstellationPoint centre, {
  required double min,
  required double max,
  required double spacing,
}) {
  var radius = 0.0;
  for (final p in points.values) {
    radius = math.max(
      radius,
      math.max((p.x - centre.x).abs(), (p.y - centre.y).abs()),
    );
  }
  if (radius == 0) return points;
  final room = math.min(
    math.min(max - centre.x, centre.x - min),
    math.min(max - centre.y, centre.y - min),
  );
  if (radius <= room) return points;
  final extent = math.max(room, math.min(spacing, radius));
  final x = centre.x.clamp(min + extent, max - extent);
  final y = centre.y.clamp(min + extent, max - extent);
  final scale = extent / radius;
  return points.map(
    (id, p) => MapEntry(id, (
      x: x + (p.x - centre.x) * scale,
      y: y + (p.y - centre.y) * scale,
    )),
  );
}
