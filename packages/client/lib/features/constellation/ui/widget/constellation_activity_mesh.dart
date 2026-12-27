import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../util/constellation_activity_timeline.dart';
import 'constellation_activity_look.dart';

const _discSegments = 24;

/// A strip is a row of vertices across it after another, each from clear over
/// the shoulder to the centre and out again.
const _stripColumns = 5;

/// The glow runs this far ahead of the point, in logical pixels, and is
/// measured this often.
const _aheadLength = 21.0;
const _aheadStep = 3.0;

const _flashSegments = 24;

/// All around. The outline fades and thins quickly toward its ends.
const _outlineSegments = 180;

/// Vertices of two discs, the flash and an outline.
const _fixedVertices =
    2 * (1 + 2 * _discSegments) +
    _stripColumns * (_flashSegments + 1) +
    _stripColumns * (_outlineSegments + 1);

/// Rows of a path strip besides those at the samples of the route: at the
/// point and ahead of it.
const _extraPathRows = 2 + _aheadLength ~/ _aheadStep;

/// No kind of shape has more indices than this for each of its vertices.
const _indicesPerVertex = 6;

/// The triangles of all active impulses, in buffers that are kept from frame
/// to frame. They are longer than what is in use and grow only when impulses
/// are added.
final class ConstellationActivityMesh {
  Float32List _positions = Float32List(0);
  Int32List _colors = Int32List(0);
  Uint16List _indices = Uint16List(0);
  int _vertexCount = 0;
  int _indexCount = 0;
  int _rimIndexCount = 0;

  /// x and y of each vertex, in viewport logical pixels.
  Float32List get positions => _positions;

  /// ARGB of each vertex, not premultiplied.
  Int32List get colors => _colors;

  /// Three for each triangle, in drawing order.
  Uint16List get indices => _indices;

  int get vertexCount => _vertexCount;

  int get indexCount => _indexCount;

  /// The first indices, up to this one, are the rims.
  int get rimIndexCount => _rimIndexCount;

  /// Writes the latest frame of [timeline].
  void update(
    ConstellationActivityTimeline timeline,
    ConstellationActivityLook look,
  ) {
    final impulses = timeline.impulses;
    _reserve(impulses);
    _vertexCount = 0;
    _indexCount = 0;

    for (final impulse in impulses) {
      _addDisc(
        impulse,
        color: look.rimColor,
        strength: look.rimStrength,
        radius: look.rimRadius,
        softEdge: look.rimSoftEdge,
      );
    }
    _rimIndexCount = _indexCount;
    for (final impulse in impulses) {
      _addPath(impulse, look);
      _addFlash(impulse, look);
    }
    for (final outline in timeline.outlines) {
      _addOutline(outline, look);
    }
    for (final impulse in impulses) {
      _addDisc(
        impulse,
        color: look.pointColor,
        strength: look.pointStrength,
        radius: look.pointRadius,
        softEdge: look.pointSoftEdge,
      );
    }
  }

  /// Makes room for [impulses] in any of their phases, so that the buffers
  /// stay the same while they play.
  void _reserve(List<ConstellationActivityImpulse> impulses) {
    var vertices = 0;
    for (final impulse in impulses) {
      final pathRows = impulse.route.samples.length + _extraPathRows;
      vertices += _fixedVertices + 2 * _stripColumns * pathRows;
    }
    if (vertices <= _colors.length) return;
    _positions = Float32List(2 * vertices);
    _colors = Int32List(vertices);
    _indices = Uint16List(_indicesPerVertex * vertices);
  }

  /// A disc on the head of [impulse].
  void _addDisc(
    ConstellationActivityImpulse impulse, {
    required Color color,
    required double strength,
    required double radius,
    required double softEdge,
  }) {
    final place = impulse.route.placeAt(impulse.headDistance);
    final alpha = strength * impulse.pointStrength * place.strength;
    if (alpha == 0) return;
    final centre = _addVertex(place.point, color, alpha);
    for (var i = 0; i < _discSegments; i++) {
      final out = Offset.fromDirection(2 * math.pi * i / _discSegments);
      final inner = _addVertex(place.point + out * radius, color, alpha);
      final outer = _addVertex(
        place.point + out * (radius + softEdge),
        color,
        0,
      );
      final isLast = i == _discSegments - 1;
      final nextInner = isLast ? centre + 1 : inner + 2;
      _addTriangle(centre, inner, nextInner);
      _addTriangle(inner, outer, nextInner);
      _addTriangle(outer, nextInner + 1, nextInner);
    }
  }

  /// The fibre with its wake and glow. Ahead of the point only glow runs.
  void _addPath(
    ConstellationActivityImpulse impulse,
    ConstellationActivityLook look,
  ) {
    final head = impulse.headDistance;
    if (head == 0) return;
    final route = impulse.route;
    final behind = [
      ...route.cumulativeLengths.takeWhile((distance) => distance < head),
      head,
    ];
    final ahead = [
      for (var step = _aheadStep; step <= _aheadLength; step += _aheadStep)
        if (head + step < route.length) head + step,
    ];

    void addRow(
      double distance, {
      required Color color,
      required double strength,
      required double shoulder,
      required double clear,
    }) {
      final place = route.placeAt(distance);
      _addRow(
        place.point,
        place.normal,
        color: color,
        alpha: strength * place.strength,
        shoulder: shoulder,
        clear: clear,
        isFirst: distance == 0,
      );
    }

    double wakeAt(double distance) =>
        look.wakeThickness(behindPoint: head - distance);
    double glowStrength(double g) =>
        look.glowStrength(g: g, onExistingEdge: route.isOnEdge);
    // The constant part of the glow belongs to the fibre. What runs ahead
    // comes and goes with the point.
    double aheadStrength(double g) =>
        impulse.pointStrength * (glowStrength(g) - glowStrength(0));

    final hasOwnGlow = look.glowClear(0) != null;
    if (hasOwnGlow) {
      for (final distance in behind.followedBy(ahead)) {
        final g = wakeAt(distance);
        addRow(
          distance,
          color: look.glowColor,
          strength: distance <= head
              ? impulse.fibreStrength * glowStrength(g)
              : aheadStrength(g),
          shoulder: look.glowFlat(g) ?? 0,
          clear: look.glowClear(g) ?? 0,
        );
      }
    }
    for (final distance in hasOwnGlow ? behind : behind.followedBy(ahead)) {
      final g = wakeAt(distance);
      addRow(
        distance,
        color: look.fibreColor,
        strength: distance <= head
            ? impulse.fibreStrength *
                  look.fibreStrength(d: head - distance, g: g)
            : aheadStrength(g),
        shoulder: look.fibreHalfWidth(g) ?? 0,
        clear: look.fibreClear(g),
      );
    }
  }

  /// An arc around the source, strongest at the departure point.
  void _addFlash(
    ConstellationActivityImpulse impulse,
    ConstellationActivityLook look,
  ) {
    final strength = look.flashStrength * impulse.flashStrength;
    if (strength == 0) return;
    final body = impulse.route.departureBody;
    final middle = (impulse.route.departure - body.centre).direction;
    for (var i = 0; i <= _flashSegments; i++) {
      final side = 2 * i / _flashSegments - 1;
      final angle = middle + side * impulse.flashReach;
      final outward = body.outwardAt(angle);
      _addRow(
        body.outlineAt(angle) + outward * impulse.flashDistance,
        outward,
        color: look.flashColor,
        alpha: strength * (1 + math.cos(math.pi * side)) / 2,
        shoulder: look.flashHalfWidth,
        clear: look.flashClear,
        isFirst: i == 0,
      );
    }
  }

  void _addOutline(
    ConstellationActivityOutline outline,
    ConstellationActivityLook look,
  ) {
    final shape = outline.shape;
    final distance = outline.distance;
    final strength =
        look.outlineStrength *
        (outline.isSelected ? look.outlineSelectedStrength : 1);
    for (var i = 0; i <= _outlineSegments; i++) {
      // The last row is at the same place as the first.
      final angle = 2 * math.pi * (i % _outlineSegments) / _outlineSegments;
      final outward = shape.outwardAt(angle);
      final section = look.outlineSection(outline.farnessAt(angle));
      _addRow(
        shape.outlineAt(angle) + outward * distance,
        outward,
        color: look.outlineColor,
        alpha: strength * outline.strengthAt(angle),
        shoulder: section.shoulder,
        shoulderStrength: section.shoulderStrength,
        clear: section.clear,
        isFirst: i == 0,
      );
    }
  }

  /// The next row of a strip, joined to the one before unless it [isFirst].
  void _addRow(
    Offset centre,
    Offset across, {
    required Color color,
    required double alpha,
    required double shoulder,
    required double clear,
    required bool isFirst,
    double shoulderStrength = 1,
  }) {
    final shoulderAlpha = alpha * shoulderStrength;
    final first = _addVertex(centre - across * clear, color, 0);
    _addVertex(centre - across * shoulder, color, shoulderAlpha);
    _addVertex(centre, color, alpha);
    _addVertex(centre + across * shoulder, color, shoulderAlpha);
    _addVertex(centre + across * clear, color, 0);
    if (isFirst) return;
    for (var i = first; i < first + _stripColumns - 1; i++) {
      final before = i - _stripColumns;
      _addTriangle(before, before + 1, i);
      _addTriangle(before + 1, i + 1, i);
    }
  }

  int _addVertex(Offset point, Color color, double alpha) {
    final index = _vertexCount++;
    _positions[2 * index] = point.dx;
    _positions[2 * index + 1] = point.dy;
    _colors[index] = color.withValues(alpha: alpha).toARGB32();
    return index;
  }

  void _addTriangle(int a, int b, int c) {
    _indices[_indexCount++] = a;
    _indices[_indexCount++] = b;
    _indices[_indexCount++] = c;
  }
}
