import 'dart:math' as math;

import 'constellation_sector_arrangement.dart';
import 'layout/layout_geometry.dart';

/// The shapes the Field arrangement editor lays the selected nodes out in.
/// A new arrangement starts on [sector].
enum ConstellationFormation { sector, row, grid, circle }

/// Where each node of a row, grid or circle goes, and the nodes whose target
/// falls outside the bounds asked for.
typedef ConstellationFormationLayout = ({
  Map<String, LPoint> targets,
  Set<String> outside,
});

/// One place per member on one straight line through [centre] along
/// [direction], centred on it, neighbours [spacing] apart.
ConstellationFormationLayout arrangeConstellationRow({
  required LPoint centre,
  required List<ConstellationSectorMember> members,
  required double direction,
  required double spacing,
  LRect? bounds,
}) => _place(
  centre: centre,
  members: members,
  direction: direction,
  bounds: bounds,
  place: (i, count) => (u: (i - (count - 1) / 2) * spacing, v: 0),
);

/// A near-square grid around [centre]: ceil(sqrt(N)) columns along
/// [direction], as many rows across it as needed (the last one filled from
/// the first column), rows and columns [spacing] apart, centred on [centre].
ConstellationFormationLayout arrangeConstellationGrid({
  required LPoint centre,
  required List<ConstellationSectorMember> members,
  required double direction,
  required double spacing,
  LRect? bounds,
}) {
  final columns = math.max(1, math.sqrt(members.length).ceil());
  final rows = math.max(1, (members.length / columns).ceil());
  return _place(
    centre: centre,
    members: members,
    direction: direction,
    bounds: bounds,
    place: (i, _) => (
      u: (i % columns - (columns - 1) / 2) * spacing,
      v: (i ~/ columns - (rows - 1) / 2) * spacing,
    ),
  );
}

/// N places at equal 2π/N steps on one circle around [centre], its radius
/// the smallest that keeps neighbours [spacing] apart:
/// `spacing / (2·sin(π/N))`. The places start half a step past the side
/// opposite [direction], so turning [direction] turns the circle.
ConstellationFormationLayout arrangeConstellationCircle({
  required LPoint centre,
  required List<ConstellationSectorMember> members,
  required double direction,
  required double spacing,
  LRect? bounds,
}) {
  final count = members.length;
  final step = count == 0 ? 0.0 : 2 * math.pi / count;
  final radius = count < 2 ? 0.0 : spacing / (2 * math.sin(math.pi / count));
  return _place(
    centre: centre,
    members: members,
    direction: direction,
    bounds: bounds,
    place: (i, _) {
      final angle = -math.pi + step * (i + 0.5);
      return (u: math.cos(angle) * radius, v: math.sin(angle) * radius);
    },
  );
}

/// Puts [members] on the places [place] gives in the formation's own frame
/// (`u` along [direction] from [centre], `v` across it), in id order: the
/// order does not depend on the input order, on where the nodes are drawn,
/// on the centre or on the direction. So turning or moving the formation
/// moves every place rigidly, and arranging an arrangement again changes
/// nothing.
ConstellationFormationLayout _place({
  required LPoint centre,
  required List<ConstellationSectorMember> members,
  required double direction,
  required ({double u, double v}) Function(int index, int count) place,
  LRect? bounds,
}) {
  final ids = [for (final member in members) member.id]..sort();
  final c = math.cos(direction);
  final s = math.sin(direction);
  final targets = <String, LPoint>{};
  for (var i = 0; i < ids.length; i++) {
    final (:u, :v) = place(i, ids.length);
    targets[ids[i]] = (
      x: centre.x + u * c - v * s,
      y: centre.y + u * s + v * c,
    );
  }
  return (
    targets: targets,
    outside: constellationTargetsOutside(targets, bounds),
  );
}
