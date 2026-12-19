import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/constellation_consts.dart';
import 'package:tentura_root/domain/constellation/constellation_formation_arrangement.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';

// Row, Grid and Circle formations for the Field arrangement editor: pure
// layouts of the selected nodes around a preview centre, turned to the
// preview direction, with neighbours exactly one footprint ([_spacing]) apart.
// Each is deterministic — the same members in any input order land on the
// same places, ties by id — and arranging an arrangement again moves nothing.

const LPoint _centre = (
  x: kConstellationCanvasCentre,
  y: kConstellationCanvasCentre,
);
const double _spacing = 90;
const double _eps = 1e-6;

Map<String, LPoint> _row(
  List<ConstellationSectorMember> members, {
  LPoint centre = _centre,
  double direction = 0,
}) => arrangeConstellationRow(
  centre: centre,
  members: members,
  direction: direction,
  spacing: _spacing,
).targets;

Map<String, LPoint> _grid(
  List<ConstellationSectorMember> members, {
  LPoint centre = _centre,
  double direction = 0,
}) => arrangeConstellationGrid(
  centre: centre,
  members: members,
  direction: direction,
  spacing: _spacing,
).targets;

Map<String, LPoint> _circle(
  List<ConstellationSectorMember> members, {
  LPoint centre = _centre,
  double direction = 0,
}) => arrangeConstellationCircle(
  centre: centre,
  members: members,
  direction: direction,
  spacing: _spacing,
).targets;

/// [count] members scattered around the centre, with the last two sharing
/// one position so only their ids can order them.
List<ConstellationSectorMember> _scattered(int count, {int seed = 7}) {
  final random = math.Random(seed);
  final members = <ConstellationSectorMember>[
    for (var i = 0; i < count; i++)
      (
        id: 'n${i.toString().padLeft(3, '0')}',
        position: (
          x: _centre.x + (random.nextDouble() - 0.5) * 2400,
          y: _centre.y + (random.nextDouble() - 0.5) * 2400,
        ),
      ),
  ];
  if (count >= 2) {
    members[count - 1] = (
      id: members[count - 1].id,
      position: members[count - 2].position,
    );
  }
  return members;
}

/// [point] in the preview's own frame: `u` along [direction] from [centre],
/// `v` across it.
({double u, double v}) _frame(LPoint point, LPoint centre, double direction) {
  final dx = point.x - centre.x;
  final dy = point.y - centre.y;
  final c = math.cos(direction);
  final s = math.sin(direction);
  return (u: dx * c + dy * s, v: -dx * s + dy * c);
}

/// The distinct values of [values], merged within [_eps], ascending.
List<double> _distinct(Iterable<double> values) {
  final sorted = values.toList()..sort();
  final out = <double>[];
  for (final value in sorted) {
    if (out.isEmpty || (value - out.last).abs() > 1e-4) out.add(value);
  }
  return out;
}

void _expectSameMap(
  Map<String, LPoint> actual,
  Map<String, LPoint> expected, {
  String reason = '',
}) {
  expect(actual.keys.toSet(), expected.keys.toSet(), reason: reason);
  for (final MapEntry(key: id, value: point) in expected.entries) {
    final got = actual[id]!;
    expect(got.x, closeTo(point.x, _eps), reason: '$reason: $id x');
    expect(got.y, closeTo(point.y, _eps), reason: '$reason: $id y');
  }
}

void _expectDeterministic(
  String name,
  Map<String, LPoint> Function(
    List<ConstellationSectorMember> members, {
    LPoint centre,
    double direction,
  })
  arrange,
) {
  for (final count in [2, 3, 12, 256]) {
    test('$name: $count members in any input order land on the same '
        'places, ties going by id', () {
      final members = _scattered(count);
      final forward = arrange(members, direction: 0.4);
      expect(forward, hasLength(count));
      _expectSameMap(
        arrange(members.reversed.toList(), direction: 0.4),
        forward,
        reason: 'reversed input',
      );
      _expectSameMap(
        arrange(members.toList()..shuffle(math.Random(3)), direction: 0.4),
        forward,
        reason: 'shuffled input',
      );
    });

    test('$name: arranging $count arranged members again moves nothing', () {
      final first = arrange(_scattered(count), direction: -1.1);
      final again = arrange([
        for (final MapEntry(key: id, value: point) in first.entries)
          (id: id, position: point),
      ], direction: -1.1);
      _expectSameMap(again, first, reason: 'second arrangement');
    });
  }
}

void main() {
  group('Row', () {
    for (final count in [2, 5, 256]) {
      for (final direction in [0.0, 0.7, -2.3]) {
        test('$count members go on one line through the centre along the '
            'direction ($direction), centred, one footprint apart', () {
          final targets = _row(_scattered(count), direction: direction);
          expect(targets, hasLength(count));
          final local = [
            for (final point in targets.values)
              _frame(point, _centre, direction),
          ];
          for (final p in local) {
            expect(p.v, closeTo(0, _eps), reason: 'on the line');
          }
          final along = local.map((p) => p.u).toList()..sort();
          for (var i = 1; i < along.length; i++) {
            expect(
              along[i] - along[i - 1],
              closeTo(_spacing, _eps),
              reason: 'neighbours $i and ${i - 1} are one footprint apart',
            );
          }
          expect(along.first + along.last, closeTo(0, _eps), reason: 'centred');
        });
      }
    }
    _expectDeterministic('Row', _row);
  });

  group('Grid', () {
    for (final (count, columns, rows) in const [
      (2, 2, 1),
      (9, 3, 3),
      (12, 4, 3),
      (256, 16, 16),
    ]) {
      for (final direction in [0.0, 0.5, 2.9]) {
        test('$count members fill $columns columns and $rows rows one '
            'footprint apart, centred and turned to the direction '
            '($direction)', () {
          final targets = _grid(_scattered(count), direction: direction);
          expect(targets, hasLength(count));
          final local = [
            for (final point in targets.values)
              _frame(point, _centre, direction),
          ];
          final us = _distinct(local.map((p) => p.u));
          final vs = _distinct(local.map((p) => p.v));
          expect(us, hasLength(columns), reason: 'columns along direction');
          expect(vs, hasLength(rows), reason: 'rows across it');
          for (final axis in [us, vs]) {
            for (var i = 1; i < axis.length; i++) {
              expect(axis[i] - axis[i - 1], closeTo(_spacing, _eps));
            }
            expect(axis.first + axis.last, closeTo(0, _eps), reason: 'centred');
          }
          final cells = {
            for (final p in local)
              (
                us.indexWhere((u) => (u - p.u).abs() < 1e-4),
                vs.indexWhere((v) => (v - p.v).abs() < 1e-4),
              ),
          };
          expect(cells, hasLength(count), reason: 'one member per cell');
        });
      }
    }
    _expectDeterministic('Grid', _grid);
  });

  group('Circle', () {
    for (final count in [2, 3, 7, 256]) {
      test('$count members sit at equal steps on the smallest circle that '
          'keeps neighbours one footprint apart', () {
        final targets = _circle(_scattered(count), direction: 0.3);
        expect(targets, hasLength(count));
        final radius = _spacing / (2 * math.sin(math.pi / count));
        if (count == 2) expect(radius, closeTo(_spacing / 2, 1e-9));
        final angles = <double>[];
        for (final point in targets.values) {
          final dx = point.x - _centre.x;
          final dy = point.y - _centre.y;
          expect(math.sqrt(dx * dx + dy * dy), closeTo(radius, _eps));
          angles.add(math.atan2(dy, dx));
        }
        angles.sort();
        final step = 2 * math.pi / count;
        for (var i = 1; i < angles.length; i++) {
          expect(angles[i] - angles[i - 1], closeTo(step, 1e-6));
        }
        expect(
          angles.first + 2 * math.pi - angles.last,
          closeTo(step, 1e-6),
          reason: 'the seam is one step too',
        );
      });
    }
    _expectDeterministic('Circle', _circle);
  });
}
