import 'dart:math' as math;
import 'dart:ui';

/// Moves [wanted] off every rect in [labels] it overlaps, by the shortest
/// single-axis shift that clears them all inside [bounds]. With
/// [allowDiagonal], also look for a free slot when both axes need to move.
/// After fit-all, [fittedViewport] keeps the chip accessible.
Rect clearMagnetOfLabels(
  Rect wanted,
  Iterable<Rect> labels, {
  required Rect bounds,
  Rect? fittedViewport,
  double gap = 4,
  bool allowDiagonal = false,
}) {
  // Keep the entire control reachable for an in-view drop, but don't pin
  // the label to the edge when the user pans its anchor offscreen.
  final boundsToFit = fittedViewport ?? bounds;
  if (fittedViewport == null && !bounds.contains(wanted.center)) return wanted;
  final obstacles = [for (final label in labels) label.inflate(gap)];
  bool clear(Rect r) => !obstacles.any(r.overlaps);

  // An oversized control can still fit on the other axis.
  final limit = Rect.fromLTRB(
    wanted.width > boundsToFit.width ? wanted.left : boundsToFit.left,
    wanted.height > boundsToFit.height ? wanted.top : boundsToFit.top,
    wanted.width > boundsToFit.width ? wanted.right : boundsToFit.right,
    wanted.height > boundsToFit.height ? wanted.bottom : boundsToFit.bottom,
  );
  bool inside(Rect r) =>
      r.left >= limit.left &&
      r.top >= limit.top &&
      r.right <= limit.right &&
      r.bottom <= limit.bottom;
  if (inside(wanted) && clear(wanted)) {
    return wanted;
  }

  // Each step is also tried pulled back onto the map, so a label near the map
  // edge still leaves a clear spot that is fully visible.
  final fittedPosition = fitFieldControlWithin(wanted, limit);
  final candidates = <Rect>[
    fittedPosition,
    for (final o in obstacles.where(limit.overlaps))
      for (final step in [
        wanted.shift(Offset(0, o.top - wanted.bottom)),
        wanted.shift(Offset(0, o.bottom - wanted.top)),
        wanted.shift(Offset(o.left - wanted.right, 0)),
        wanted.shift(Offset(o.right - wanted.left, 0)),
      ]) ...[step, fitFieldControlWithin(step, limit)],
  ]..sort((a, b) => _shift(wanted, a).compareTo(_shift(wanted, b)));

  for (final candidate in candidates) {
    if (inside(candidate) && clear(candidate)) return candidate;
  }
  // In a crowded row or column, every single-axis escape can be blocked
  // even though there is a free slot nearby. Sweep rows at obstacle edges
  // and find the nearest usable horizontal gap on each row.
  // Keep the control reachable even when no clear slot fits.
  return (allowDiagonal ? _freeSlot(fittedPosition, obstacles, limit) : null) ??
      fittedPosition;
}

Rect? _freeSlot(Rect wanted, List<Rect> obstacles, Rect bounds) {
  final ordered = obstacles.where(bounds.overlaps).toList()
    ..sort((a, b) => a.left.compareTo(b.left));
  final rows = {
    wanted.top,
    bounds.top,
    bounds.bottom - wanted.height,
    for (final obstacle in ordered) ...[
      obstacle.top - wanted.height,
      obstacle.bottom,
    ],
  };
  Rect? best;
  var distance = double.infinity;
  for (final y in rows) {
    final bottom = y + wanted.height;
    if (y < bounds.top ||
        bottom > bounds.bottom ||
        (y - wanted.top).abs() >= distance) {
      continue;
    }
    void considerGap(double left, double right) {
      final maxLeft = right - wanted.width;
      if (maxLeft < left) return;
      final x = wanted.left.clamp(left, maxLeft);
      final candidate = Rect.fromLTWH(x, y, wanted.width, wanted.height);
      final shift = _shift(wanted, candidate);
      if (shift < distance) {
        distance = shift;
        best = candidate;
      }
    }

    var left = bounds.left;
    for (final obstacle in ordered) {
      if (obstacle.bottom <= y || obstacle.top >= bottom) continue;
      considerGap(left, obstacle.left);
      left = math.max(left, obstacle.right);
    }
    considerGap(left, bounds.right);
  }
  return best;
}

double _shift(Rect from, Rect to) =>
    math.max((to.left - from.left).abs(), (to.top - from.top).abs());

/// Slide a measured control onto the map without scaling or clipping it.
Rect fitFieldControlWithin(Rect r, Rect bounds) => r.shift(
  Offset(
    r.left < bounds.left
        ? bounds.left - r.left
        : math.min(0, bounds.right - r.right),
    r.top < bounds.top
        ? bounds.top - r.top
        : math.min(0, bounds.bottom - r.bottom),
  ),
);
