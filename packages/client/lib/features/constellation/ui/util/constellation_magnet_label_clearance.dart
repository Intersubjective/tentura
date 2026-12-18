import 'dart:math' as math;
import 'dart:ui';

/// Moves [wanted] off every rect in [labels] it overlaps, by the shortest
/// shift that clears them all, preferring a result inside [bounds].
/// After fit-all, [fittedViewport] keeps the chip accessible.
Rect clearMagnetOfLabels(
  Rect wanted,
  Iterable<Rect> labels, {
  required Rect bounds,
  Rect? fittedViewport,
  double gap = 4,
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
  // Keep the menu accessible even if no clear spot fits.
  return fittedPosition;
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
