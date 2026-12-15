import 'dart:math' as math;

import 'package:tentura_root/domain/constellation/constellation_geometry.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:test/test.dart';

void main() {
  test(
    'equal radii place three members on the same centred ring as the client',
    () {
      // Same members, direction and band as the equal-radii case in
      // constellation_sector_arrangement_test.dart.
      const c = kConstellationCanvasCentre;
      const direction = math.pi / 2;
      ({double x, double y}) polar(double angle) => (
        x: c + math.cos(angle) * 300,
        y: c + math.sin(angle) * 300,
      );
      final layout = arrangeConstellationSector(
        centre: (x: c, y: c),
        members: [
          (id: 'a', position: polar(0.1)),
          (id: 'b', position: polar(2)),
          (id: 'c', position: polar(-2.5)),
        ],
        direction: direction,
        span: math.pi / 2,
        innerRadius: 300,
        outerRadius: 300,
        minSpacing: 100,
      );

      expect(layout.targets.keys, unorderedEquals(['a', 'b', 'c']));
      expect(layout.rings, [300]);
      expect(layout.inner, 300);
      expect(layout.outer, 300);
      expect(layout.start, closeTo(direction - math.pi / 4, 1e-12));
      expect(layout.sweep, closeTo(math.pi / 2, 1e-12));

      // Check the client's angular assertions in member order as well as
      // the corresponding Cartesian targets, so swapping members fails too.
      final angles = <double>[];
      for (final id in ['a', 'b', 'c']) {
        final point = layout.targets[id]!;
        angles.add(math.atan2(point.y - c, point.x - c));
      }
      expect(angles[0] - layout.start, closeTo(math.pi / 12, 1e-9));
      expect(angles[1] - angles[0], closeTo(math.pi / 6, 1e-9));
      expect(angles[2] - angles[1], closeTo(math.pi / 6, 1e-9));
      expect(angles[1], closeTo(direction, 1e-9));

      final y = c + 150 * math.sqrt(3);
      for (final (id, x, targetY) in [
        ('a', c + 150, y),
        ('b', c, c + 300),
        ('c', c - 150, y),
      ]) {
        expect(layout.targets[id]!.x, closeTo(x, 1e-9), reason: '$id.x');
        expect(layout.targets[id]!.y, closeTo(targetY, 1e-9), reason: '$id.y');
      }
    },
  );
}
