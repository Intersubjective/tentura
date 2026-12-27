import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

// Geometry of a Field activity impulse: its path from the acting person to the
// target and the target's outline it lights up. No painting.
//
// Coordinates are viewport logical pixels, y down. Angles are radians as
// `atan2(dy, dx)`.

/// The path starts and ends this far outside the bodies.
const _endClearance = 3.0;

/// Free room a route wants around other bodies and name plates.
const _obstacleMargin = 6.0;

/// The middle of a free route stays this far inside the viewport.
const _viewportMargin = 8.0;

/// The path fades out over this distance to another body or a name plate.
const _bodyFade = 5.0;
const _plateFade = 3.0;

const _bodyCost = 4.0;
const _plateCost = 0.5;
const _latePlateCost = 1.5;
const _latePlateFrom = 0.66;
const _viewportEdgeCost = 20.0;

/// Bends of the candidate routes as factors of the bow, and where along the way
/// their control point lies. On equal cost the earlier one wins.
const _sides = [1.0, -1.0, 0.5, -0.5, 1.8, -1.8, 2.6, -2.6];
const _controlPositions = [0.5, 0.25, 0.75];

const _sampleSpacing = 3.0;
const _minSegments = 16;

const _litStep = 5 * math.pi / 180;
const _litSteps = 30;
const _litOvershoot = 10 * math.pi / 180;

/// The shape of a body on the Field, as an impulse meets it.
abstract interface class ConstellationActivityShape {
  Offset get centre;

  /// The outline point on the ray from [centre] at [angle].
  Offset outlineAt(double angle);

  /// The unit normal of the outline at [outlineAt], pointing outward.
  Offset outwardAt(double angle);

  /// Distance of [point] from the outline, negative inside the shape.
  double distanceTo(Offset point);

  ConstellationActivityShape translate(Offset offset);
}

@immutable
final class ConstellationActivityCircle implements ConstellationActivityShape {
  const ConstellationActivityCircle({
    required this.centre,
    required this.radius,
  });

  @override
  final Offset centre;

  final double radius;

  @override
  Offset outlineAt(double angle) =>
      centre + Offset.fromDirection(angle, radius);

  @override
  Offset outwardAt(double angle) => Offset.fromDirection(angle);

  @override
  double distanceTo(Offset point) => (point - centre).distance - radius;

  @override
  ConstellationActivityCircle translate(Offset offset) =>
      ConstellationActivityCircle(centre: centre + offset, radius: radius);
}

/// [cornerRadius] is above zero and at most half the shortest side of [rect].
@immutable
final class ConstellationActivityRoundedRect
    implements ConstellationActivityShape {
  const ConstellationActivityRoundedRect({
    required this.rect,
    required this.cornerRadius,
  });

  final Rect rect;
  final double cornerRadius;

  @override
  Offset get centre => rect.center;

  /// Centre of the bottom right corner's arc, from [centre].
  Offset get _cornerCentre => Offset(
    rect.width / 2 - cornerRadius,
    rect.height / 2 - cornerRadius,
  );

  @override
  Offset outlineAt(double angle) {
    final ray = Offset.fromDirection(angle);
    // By symmetry, work in the bottom right quadrant.
    final dx = ray.dx.abs();
    final dy = ray.dy.abs();
    final toSide = math.min(rect.width / 2 / dx, rect.height / 2 / dy);
    final corner = _cornerCentre;
    if (dx * toSide <= corner.dx || dy * toSide <= corner.dy) {
      return centre + ray * toSide;
    }
    final along = corner.dx * dx + corner.dy * dy;
    final toArc =
        along +
        math.sqrt(
          along * along - corner.distanceSquared + cornerRadius * cornerRadius,
        );
    return centre + ray * toArc;
  }

  @override
  Offset outwardAt(double angle) {
    final point = outlineAt(angle);
    final inner = rect.deflate(cornerRadius);
    final outward =
        point -
        Offset(
          point.dx.clamp(inner.left, inner.right),
          point.dy.clamp(inner.top, inner.bottom),
        );
    return outward / outward.distance;
  }

  @override
  double distanceTo(Offset point) =>
      _distanceToRect(point, rect.deflate(cornerRadius)) - cornerRadius;

  @override
  ConstellationActivityRoundedRect translate(Offset offset) =>
      ConstellationActivityRoundedRect(
        rect: rect.shift(offset),
        cornerRadius: cornerRadius,
      );
}

/// A chosen route, sampled from [departure] to [arrival].
@immutable
final class ConstellationActivityRoute {
  const ConstellationActivityRoute._({
    required this.samples,
    required this.cumulativeLengths,
    required this.strengths,
    required this.departureBody,
    required this.outline,
    required this.litAngle,
    required this.isOnEdge,
    required this.isTargetSelected,
    required this._otherBodies,
    required this._plates,
  });

  final List<Offset> samples;

  /// Length of the path up to each of the [samples].
  final List<double> cumulativeLengths;

  /// How strongly the path shows at each of the [samples], 0 to 1: it fades
  /// out near other bodies and name plates.
  final List<double> strengths;

  /// What the path leaves: the source, or its online halo.
  final ConstellationActivityCircle departureBody;

  /// What lights up on arrival: the target, or its selection ring.
  final ConstellationActivityShape outline;

  /// Angle of the lit centre of the [outline].
  final double litAngle;

  /// Whether the path follows an edge that is drawn.
  final bool isOnEdge;

  final bool isTargetSelected;

  final List<ConstellationActivityCircle> _otherBodies;
  final List<Rect> _plates;

  Offset get departure => samples.first;

  Offset get arrival => samples.last;

  double get length => cumulativeLengths.last;

  /// The point [distance] along the path from [departure].
  Offset pointAt(double distance) => placeAt(distance).point;

  /// The point [distance] along the path from [departure], the unit normal of
  /// the path there and how strongly the path shows.
  ({Offset point, Offset normal, double strength}) placeAt(double distance) {
    var i = 1;
    while (i < samples.length - 1 && distance > cumulativeLengths[i]) {
      i++;
    }
    final begin = cumulativeLengths[i - 1];
    final way = samples[i] - samples[i - 1];
    final part = (distance - begin) / (cumulativeLengths[i] - begin);
    final point = part < 1 ? samples[i - 1] + way * part : samples[i];
    return (
      point: point,
      normal: Offset(-way.dy, way.dx) / way.distance,
      strength: _strengthAt(point, _otherBodies, _plates),
    );
  }

  /// The same route moved by [offset]; it is not chosen again.
  ConstellationActivityRoute translate(Offset offset) =>
      ConstellationActivityRoute._(
        samples: [for (final sample in samples) sample + offset],
        cumulativeLengths: cumulativeLengths,
        strengths: strengths,
        departureBody: departureBody.translate(offset),
        outline: outline.translate(offset),
        litAngle: litAngle,
        isOnEdge: isOnEdge,
        isTargetSelected: isTargetSelected,
        otherBodies: [for (final body in _otherBodies) body.translate(offset)],
        plates: [for (final plate in _plates) plate.shift(offset)],
      );
}

/// The route of an impulse from [source] to [target], or null when there is no
/// room for one between them.
///
/// With [edgeDrawn] it follows the straight edge of the pair. Otherwise it is
/// the cheapest curve around [otherBodies] and name [plates] in [viewport].
/// [otherBodies] excludes the source and the target. [selectionRingRadius] is
/// set for a selected target, [sourceHaloRadius] (outer radius) for an online
/// source.
ConstellationActivityRoute? constellationActivityRoute({
  required ConstellationActivityCircle source,
  required ConstellationActivityShape target,
  required Rect viewport,
  List<ConstellationActivityCircle> otherBodies = const [],
  List<Rect> plates = const [],
  bool edgeDrawn = false,
  double? selectionRingRadius,
  double? sourceHaloRadius,
}) {
  final departureBody = ConstellationActivityCircle(
    centre: source.centre,
    radius: sourceHaloRadius ?? source.radius,
  );
  final outline = selectionRingRadius == null
      ? target
      : ConstellationActivityCircle(
          centre: target.centre,
          radius: selectionRingRadius,
        );
  final gap = outline.distanceTo(source.centre) - departureBody.radius;
  if (gap <= 2 * _endClearance) {
    return null;
  }

  final curve = edgeDrawn
      ? _Curve.straight(source.centre, target.centre)
      : _cheapestCurve(
          source: source,
          target: target,
          viewport: viewport,
          otherBodies: otherBodies,
          plates: plates,
        );
  final samples = curve.sampleBetween(
    curve.exitFrom(departureBody, start: 0, end: 1),
    curve.exitFrom(outline, start: 1, end: 0),
  );
  final cumulativeLengths = [0.0];
  for (var i = 1; i < samples.length; i++) {
    cumulativeLengths.add(
      cumulativeLengths.last + (samples[i] - samples[i - 1]).distance,
    );
  }
  return ConstellationActivityRoute._(
    samples: samples,
    cumulativeLengths: cumulativeLengths,
    strengths: [
      for (final sample in samples) _strengthAt(sample, otherBodies, plates),
    ],
    departureBody: departureBody,
    outline: outline,
    litAngle: _litAngle(
      outline,
      arrivalAngle: (samples.last - outline.centre).direction,
      plates: plates,
    ),
    isOnEdge: edgeDrawn,
    isTargetSelected: selectionRingRadius != null,
    otherBodies: otherBodies,
    plates: plates,
  );
}

/// A quadratic Bézier curve.
final class _Curve {
  const _Curve(this.from, this.control, this.to);

  _Curve.straight(Offset from, Offset to) : this(from, (from + to) / 2, to);

  final Offset from;
  final Offset control;
  final Offset to;

  Offset at(double t) =>
      from * ((1 - t) * (1 - t)) + control * (2 * t * (1 - t)) + to * (t * t);

  /// Where the curve, followed from [start] inside [body] towards [end], is
  /// first [_endClearance] outside it.
  double exitFrom(
    ConstellationActivityShape body, {
    required double start,
    required double end,
  }) {
    const steps = 64;
    const halvings = 20;
    bool isOutside(double t) => body.distanceTo(at(t)) >= _endClearance;

    var inside = start;
    var outside = end;
    for (var i = 1; i < steps; i++) {
      final t = start + (end - start) * i / steps;
      if (isOutside(t)) {
        outside = t;
        break;
      }
      inside = t;
    }
    for (var i = 0; i < halvings; i++) {
      final middle = (inside + outside) / 2;
      if (isOutside(middle)) {
        outside = middle;
      } else {
        inside = middle;
      }
    }
    return outside;
  }

  List<Offset> sampleBetween(double start, double end) {
    final segments = math.max(
      _minSegments,
      ((at(end) - at(start)).distance / _sampleSpacing).ceil(),
    );
    return [
      for (var i = 0; i <= segments; i++)
        at(start + (end - start) * i / segments),
    ];
  }
}

_Curve _cheapestCurve({
  required ConstellationActivityCircle source,
  required ConstellationActivityShape target,
  required Rect viewport,
  required List<ConstellationActivityCircle> otherBodies,
  required List<Rect> plates,
}) {
  final from = source.centre;
  final to = target.centre;
  final way = to - from;
  final distance = way.distance;
  final normal = Offset(-way.dy, way.dx) / distance;
  final bow = (0.16 * distance).clamp(8.0, 64.0);
  final grownPlates = [
    for (final plate in plates) plate.inflate(_obstacleMargin),
  ];

  double obstacleCost(_Curve curve) {
    var cost = 0.0;
    for (var step = 2; step <= 22; step++) {
      final point = curve.at(step / 24);
      for (final body in otherBodies) {
        if (body.distanceTo(point) < _obstacleMargin) {
          cost += _bodyCost;
        }
      }
    }
    for (var step = 1; step <= 47; step++) {
      final t = step / 48;
      final point = curve.at(t);
      if (source.distanceTo(point) < 0 || target.distanceTo(point) < 0) {
        continue;
      }
      for (final plate in grownPlates) {
        if (plate.contains(point)) {
          cost += t > _latePlateFrom ? _latePlateCost : _plateCost;
        }
      }
    }
    if (_distanceToRect(curve.at(0.5), viewport) > -_viewportMargin) {
      cost += _viewportEdgeCost;
    }
    return cost;
  }

  var best = _Curve.straight(from, to);
  var bestCost = double.infinity;
  for (final side in _sides) {
    for (final position in _controlPositions) {
      final curve = _Curve(
        from,
        from + way * position + normal * (2 * bow * side),
        to,
      );
      final cost =
          0.8 * side.abs() + 2 * (position - 0.5).abs() + obstacleCost(curve);
      if (cost < bestCost) {
        best = curve;
        bestCost = cost;
      }
    }
  }
  return best;
}

double _strengthAt(
  Offset point,
  List<ConstellationActivityCircle> otherBodies,
  List<Rect> plates,
) {
  var strength = 1.0;
  for (final body in otherBodies) {
    strength = math.min(strength, body.distanceTo(point) / _bodyFade);
  }
  for (final plate in plates) {
    strength = math.min(strength, _distanceToRect(point, plate) / _plateFade);
  }
  return math.max(strength, 0);
}

/// [arrivalAngle], or when a plate covers it, a little beyond the nearest
/// uncovered angle; clockwise first.
double _litAngle(
  ConstellationActivityShape outline, {
  required double arrivalAngle,
  required List<Rect> plates,
}) {
  bool isFree(double angle) {
    final point = outline.outlineAt(angle);
    return !plates.any((plate) => plate.contains(point));
  }

  if (isFree(arrivalAngle)) {
    return arrivalAngle;
  }
  for (var step = 1; step <= _litSteps; step++) {
    for (final direction in const [1, -1]) {
      final angle = arrivalAngle + direction * step * _litStep;
      if (isFree(angle)) {
        return angle + direction * _litOvershoot;
      }
    }
  }
  return arrivalAngle;
}

/// Distance of [point] from the edge of [rect], negative inside.
double _distanceToRect(Offset point, Rect rect) {
  final dx = math.max(rect.left - point.dx, point.dx - rect.right);
  final dy = math.max(rect.top - point.dy, point.dy - rect.bottom);
  return dx <= 0 && dy <= 0
      ? math.max(dx, dy)
      : Offset(math.max(dx, 0), math.max(dy, 0)).distance;
}
