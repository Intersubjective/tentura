/// What the Field activity painter draws for the impulses of a timeline.
///
/// `ui.Vertices` cannot be read back, so the painter shows the mesh it has
/// drawn. What these tests use of it:
///
///   ConstellationActivityPainter(timeline: ..., look: ...), a CustomPainter
///     mesh: the mesh as the latest `paint` drew it
///   ConstellationActivityMesh (constellation_activity_mesh.dart)
///     positions (Float32List): x, y of each vertex, viewport logical pixels
///     colors (Int32List): ARGB of each vertex, not premultiplied
///     indices (Uint16List): three for each triangle, in drawing order
///     indexCount: how many of the indices are in use
///     rimIndexCount: how many of these, from the first on, are rims. In dark
///       they are the first draw call and the others the second one.
///
/// The three lists are buffers: they may be longer than what is in use.
/// The point, a rim, the light fibre, the light glow, the dark fibre with its
/// glow, an outline and a sender flash are separate shapes: triangles of two
/// of them share no vertex. Nothing else about the layout of the vertices is
/// assumed: a strength at a place is read from the triangles that cover it.
///
/// Expected numbers are written out from the drawing parameters (Appendix A of
/// docs/plans/activity-edges-plan.md). Alphas are those of one shape, before
/// blending.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/activity/constellation_activity_pacing.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_activity.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_geometry.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_timeline.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_activity_look.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_activity_painter.dart';

/// Planned time of the first impulse.
const _t0 = 10.0;

/// Seconds after the start of an impulse whose path is at most 104 px long.
const _midTravel = 0.535;
const _landing = 0.91;
const _end = 1.66;

/// Of a 300 px path: 0.16 s and half of the longest travel time.
const _midTravelOf300 = 0.71;

const _bodyRadius = 20.0;

/// An alpha up to this is dark: one step of 8 bits, with room for rounding.
const _unlit = 0.005;

const _viewport = Rect.fromLTRB(-5000, -5000, 5000, 5000);

const _brightnesses = [Brightness.light, Brightness.dark];

ConstellationActivityLook _lookOf(Brightness brightness) =>
    ConstellationActivityLook.fromTheme(
      brightness == Brightness.light
          ? TenturaTheme.light()
          : TenturaTheme.dark(),
    );

Duration _sec(num seconds) =>
    Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());

/// Wake thickness at [behind] px behind the point; negative is ahead.
double _wake(double behind) {
  final x = behind - 6;
  return x <= 0
      ? math.exp(-x * x / 130)
      : 0.7 * math.exp(-x * x / 800) + 0.3 * math.exp(-x / 36);
}

double _fibreAlpha(Brightness brightness, double d) =>
    brightness == Brightness.light
    ? 0.34 + 0.28 * math.exp(-d / 90) + 0.14 * _wake(d)
    : 0.26 + 0.22 * math.exp(-d / 120) + 0.50 * _wake(d);

double _fibreClear(Brightness brightness, double d) =>
    brightness == Brightness.light
    ? 1.3 + 0.4 * _wake(d)
    : 3.2 + 4.3 * _wake(d);

// Routes.

ConstellationActivityRoute _edgeRoute(
  double length, {
  double from = math.pi,
  Offset target = Offset.zero,
  bool edgeDrawn = true,
  double? selectionRingRadius,
  double? sourceHaloRadius,
  List<Rect> plates = const [],
}) => constellationActivityRoute(
  source: ConstellationActivityCircle(
    centre: _sourceCentre(length, from: from, target: target),
    radius: _bodyRadius,
  ),
  target: ConstellationActivityCircle(centre: target, radius: _bodyRadius),
  viewport: _viewport,
  edgeDrawn: edgeDrawn,
  selectionRingRadius: selectionRingRadius,
  sourceHaloRadius: sourceHaloRadius,
  plates: plates,
)!;

/// Where the source is so that the straight path is [length] px long: it ends
/// 3 px outside both bodies.
Offset _sourceCentre(
  double length, {
  double from = math.pi,
  Offset target = Offset.zero,
}) => target + Offset.fromDirection(from, length + 2 * (_bodyRadius + 3));

/// A bowed path of about 300 px with nothing in its way.
ConstellationActivityRoute _freeRoute() {
  final route = _edgeRoute(290, edgeDrawn: false);
  expect(route.length, inInclusiveRange(290, 325), reason: 'route fixture');
  final middle = route.pointAt(route.length / 2);
  expect(middle.dy.abs(), greaterThan(20), reason: 'the route is bowed');
  return route;
}

ConstellationActivityRoute _rectRoute() {
  final route = constellationActivityRoute(
    source: const ConstellationActivityCircle(
      centre: Offset(-105, -60),
      radius: _bodyRadius,
    ),
    target: ConstellationActivityRoundedRect(
      rect: Rect.fromCenter(center: Offset.zero, width: 60, height: 40),
      cornerRadius: 12,
    ),
    viewport: _viewport,
    edgeDrawn: true,
  )!;
  expect(route.length, lessThan(104), reason: 'it lands with the others');
  return route;
}

/// The place on [route] nearest to [point].
({double along, double distance}) _project(
  ConstellationActivityRoute route,
  Offset point,
) {
  var along = 0.0;
  var nearest = double.infinity;
  for (var i = 1; i < route.samples.length; i++) {
    final from = route.samples[i - 1];
    final way = route.samples[i] - from;
    final toPoint = point - from;
    final part =
        ((toPoint.dx * way.dx + toPoint.dy * way.dy) / way.distanceSquared)
            .clamp(0.0, 1.0);
    final distance = (toPoint - way * part).distance;
    if (distance < nearest) {
      nearest = distance;
      along = route.cumulativeLengths[i - 1] + way.distance * part;
    }
  }
  return (along: along, distance: nearest);
}

/// The unit normal of [route] at [along].
Offset _normalAt(ConstellationActivityRoute route, double along) {
  final way = route.pointAt(along + 1) - route.pointAt(along - 1);
  return Offset(-way.dy, way.dx) / way.distance;
}

// The mesh.

typedef _Vertex = ({Offset at, double alpha, int rgb});

final class _Triangle {
  _Triangle(this.order, this.vertices, {required this.isInRimRange});

  /// Position in the drawing order.
  final int order;
  final List<_Vertex> vertices;
  final bool isInRimRange;

  bool get isLit => vertices.any((vertex) => vertex.alpha > 0);

  double get area {
    final a = vertices[1].at - vertices[0].at;
    final b = vertices[2].at - vertices[0].at;
    return (a.dx * b.dy - a.dy * b.dx).abs() / 2;
  }

  /// Null outside the triangle. On an edge, which a neighbour may share, it is
  /// not `isInside`.
  ({double alpha, bool isInside})? sampleAt(Offset point) {
    final [a, b, c] = vertices;
    final ab = b.at - a.at;
    final ac = c.at - a.at;
    final ap = point - a.at;
    final whole = ab.dx * ac.dy - ab.dy * ac.dx;
    final ofB = (ap.dx * ac.dy - ap.dy * ac.dx) / whole;
    final ofC = (ab.dx * ap.dy - ab.dy * ap.dx) / whole;
    final ofA = 1 - ofB - ofC;
    final least = math.min(ofA, math.min(ofB, ofC));
    if (least < -1e-3) return null;
    return (
      alpha: ofA * a.alpha + ofB * b.alpha + ofC * c.alpha,
      isInside: least > 1e-3,
    );
  }
}

/// Triangles that hang together.
final class _Shape {
  _Shape(this.triangles);

  final List<_Triangle> triangles;

  Iterable<_Vertex> get vertices => triangles.expand((t) => t.vertices);

  double get maxAlpha => vertices.map((v) => v.alpha).reduce(math.max);

  /// Colour of the most opaque vertex.
  int get rgb => vertices.reduce((a, b) => b.alpha > a.alpha ? b : a).rgb;

  /// Triangles that lie over each other add up, neighbours do not.
  double alphaAt(Offset point) {
    var inside = 0.0;
    var onEdge = 0.0;
    for (final triangle in triangles) {
      final sample = triangle.sampleAt(point);
      if (sample == null) continue;
      if (sample.isInside) {
        inside += sample.alpha;
      } else {
        onEdge = math.max(onEdge, sample.alpha);
      }
    }
    return math.max(inside, onEdge);
  }
}

/// Shapes of one kind. Where two of them overlap they add up, as on screen.
extension on List<_Shape> {
  double alphaAt(Offset point) =>
      map((shape) => shape.alphaAt(point)).fold(0, (sum, a) => sum + a);

  double get maxAlpha => map((shape) => shape.maxAlpha).fold(0, math.max);

  Iterable<_Vertex> get vertices => expand((shape) => shape.vertices);

  Iterable<_Vertex> get litVertices => vertices.where((v) => v.alpha > 0);

  Iterable<int> get order => expand((s) => s.triangles).map((t) => t.order);
}

bool _isColour(int rgb, Color colour) {
  final argb = colour.toARGB32();
  return [0, 8, 16].every(
    (shift) => ((rgb >> shift & 0xFF) - (argb >> shift & 0xFF)).abs() <= 1,
  );
}

/// One painted frame, sorted into what its shapes stand for. Only what can be
/// seen counts: triangles without area or with three clear corners are left
/// out.
final class _Frame {
  _Frame(this._field, ConstellationActivityPainter painter) {
    final mesh = painter.mesh;
    final Float32List positions = mesh.positions;
    final Int32List colors = mesh.colors;
    final Uint16List indices = mesh.indices;
    final int indexCount = mesh.indexCount;
    final int rimIndexCount = mesh.rimIndexCount;
    expect(indexCount % 3, 0);
    expect(rimIndexCount % 3, 0);
    expect(rimIndexCount, lessThanOrEqualTo(indexCount));

    // Vertices at one place with one colour count as the same, so it does not
    // matter if triangles share them.
    final parents = <_Vertex, _Vertex>{};
    _Vertex root(_Vertex vertex) {
      var top = vertex;
      for (var up = parents[top]; up != null && up != top; up = parents[top]) {
        top = up;
      }
      return parents[vertex] = top;
    }

    for (var i = 0; i < indexCount; i += 3) {
      final triangle = _Triangle(i ~/ 3, [
        for (final index in indices.sublist(i, i + 3))
          (
            at: Offset(positions[2 * index], positions[2 * index + 1]),
            alpha: (colors[index] >> 24 & 0xFF) / 255,
            rgb: colors[index] & 0xFFFFFF,
          ),
      ], isInRimRange: i < rimIndexCount);
      if (!triangle.isLit || triangle.area < 1e-6) continue;
      triangles.add(triangle);
      final [a, b, c] = triangle.vertices;
      parents[root(a)] = root(b);
      parents[root(b)] = root(c);
    }
    final shapes = <_Vertex, List<_Triangle>>{};
    for (final triangle in triangles) {
      (shapes[root(triangle.vertices.first)] ??= []).add(triangle);
    }
    for (final shape in shapes.values.map(_Shape.new)) {
      _listFor(shape).add(shape);
    }
  }

  final _Field _field;
  final triangles = <_Triangle>[];

  final points = <_Shape>[];
  final rims = <_Shape>[];

  /// With the wake; in dark also with the glow.
  final fibres = <_Shape>[];

  /// Light only.
  final glows = <_Shape>[];
  final outlines = <_Shape>[];
  final flashes = <_Shape>[];

  Iterable<_Vertex> get vertices => triangles.expand((t) => t.vertices);

  List<_Shape> _listFor(_Shape shape) {
    final look = _field.look;
    final timeline = _field.timeline;
    if (_isColour(shape.rgb, look.rimColor)) return rims;
    if (_isColour(shape.rgb, look.pointColor) &&
        timeline.impulses.any(
          (impulse) => shape.vertices.every(
            (v) => (v.at - impulse.head).distance <= 3.9,
          ),
        )) {
      return points;
    }
    if (look.glowColor != look.fibreColor &&
        _isColour(shape.rgb, look.glowColor)) {
      return glows;
    }
    // An arc around the source, near its middle distance of 3.75 px.
    final source = _field.source;
    if (source != null &&
        shape.vertices.every(
          (v) => (source.distanceTo(v.at) - 3.75).abs() <= 4,
        )) {
      return flashes;
    }
    if (timeline.outlines.any(
      (outline) => shape.vertices.every(
        (v) =>
            (outline.shape.distanceTo(v.at) - outline.distance).abs() <=
            look.outlineContactClear + 1,
      ),
    )) {
      return outlines;
    }
    return fibres;
  }
}

ConstellationActivityStart _start(
  num at, {
  String person = 'P1',
  String beacon = 'B1',
}) => (
  at: _sec(at),
  event: ConstellationActivityEvent(
    personId: person,
    beaconId: beacon,
    slot: DateTime.utc(2031, 3, 4, 10),
  ),
);

/// A timeline with the painter of one theme. Times are seconds after [_t0].
final class _Field {
  /// The routes of the people P1, P2, ... to the object B1, or to one object
  /// each with [ownObjects]. Each starts [stagger] s after the one before.
  _Field(
    this.brightness,
    this.routes, {
    double stagger = 0,
    bool ownObjects = false,
    this.source,
  }) {
    for (var i = 0; i < routes.length; i++) {
      timeline.add(
        _start(
          _t0 + i * stagger,
          person: 'P${i + 1}',
          beacon: ownObjects ? 'B${i + 1}' : 'B1',
        ),
      );
    }
  }

  final Brightness brightness;
  final List<ConstellationActivityRoute> routes;

  /// The body or halo that the sender flash surrounds, for tests of it.
  final ConstellationActivityCircle? source;

  late final look = _lookOf(brightness);
  late final timeline = ConstellationActivityTimeline(
    resolve: (start) =>
        routes[int.parse(start.event.personId.substring(1)) - 1],
  );
  late final painter = ConstellationActivityPainter(
    timeline: timeline,
    look: look,
  );

  ConstellationActivityImpulse get impulse => timeline.impulses.single;
  ConstellationActivityOutline get outline => timeline.outlines.single;

  void tick(num seconds) => timeline.tick(_sec(_t0 + seconds));

  List<Invocation> paint() {
    final canvas = TestRecordingCanvas();
    painter.paint(canvas, const Size(800, 600));
    return [for (final call in canvas.invocations) call.invocation];
  }

  _Frame frameAt(num seconds) {
    tick(seconds);
    paint();
    return _Frame(this, painter);
  }
}

/// Whether `drawVertices` leaves the vertex colours as they are when its
/// argument [mode] blends [paint] (the source) into them (the destination).
bool _showsVertexColours(BlendMode mode, Color paint) => switch (mode) {
  BlendMode.dst => true,
  BlendMode.modulate || BlendMode.multiply => paint.toARGB32() == 0xFFFFFFFF,
  BlendMode.srcOver ||
  BlendMode.dstOver ||
  BlendMode.srcATop ||
  BlendMode.plus => paint.a == 0,
  _ => false,
};

/// How far from its contact at [litAngle] an outline is lit, in radians.
double _spreadOf(ConstellationActivityOutline outline, double litAngle) {
  var lit = 0.0;
  var dark = math.pi;
  for (var i = 0; i < 40; i++) {
    final middle = (lit + dark) / 2;
    if (outline.strengthAt(litAngle + middle) > 0) {
      lit = middle;
    } else {
      dark = middle;
    }
  }
  expect(lit, inInclusiveRange(0.7, 1.8), reason: 'spread of the timeline');
  return lit;
}

/// Strengths across a line: `centre` is the middle of its strongest part.
typedef _Profile = ({double centre, double peak});

_Profile _profile(
  double Function(double offset) alphaAt, {
  required double from,
  required double to,
}) {
  final offsets = [for (var o = from; o <= to; o += 0.02) o];
  final alphas = offsets.map(alphaAt).toList();
  final peak = alphas.reduce(math.max);
  expect(peak, greaterThan(_unlit), reason: 'nothing is lit here');
  final first = alphas.indexWhere((a) => a >= 0.9 * peak);
  final last = alphas.lastIndexWhere((a) => a >= 0.9 * peak);
  return (centre: (offsets[first] + offsets[last]) / 2, peak: peak);
}

/// The outline of [shape] at [angle], as strengths over the distance from the
/// shape, measured square to it.
({_Profile profile, double Function(double distance) alphaAt}) _outlineAcross(
  _Frame frame,
  ConstellationActivityShape shape,
  double angle,
) {
  final foot = shape.outlineAt(angle);
  const h = 0.01;
  final slope = Offset(
    shape.distanceTo(foot + const Offset(h, 0)) -
        shape.distanceTo(foot - const Offset(h, 0)),
    shape.distanceTo(foot + const Offset(0, h)) -
        shape.distanceTo(foot - const Offset(0, h)),
  );
  final outward = slope / slope.distance;
  double alphaAt(double distance) =>
      frame.outlines.alphaAt(foot + outward * distance);
  return (profile: _profile(alphaAt, from: -2, to: 10), alphaAt: alphaAt);
}

/// [angle] as a turn between -pi and pi.
double _turn(double angle) => math.atan2(math.sin(angle), math.cos(angle));

void _inBothThemes(String description, void Function(Brightness) body) {
  for (final brightness in _brightnesses) {
    test('${brightness.name}: $description', () => body(brightness));
  }
}

void main() {
  group('Activity painter draw calls', () {
    /// Six impulses in different phases, each to its own object.
    List<ConstellationActivityRoute> routes(int count) => [
      for (var i = 0; i < count; i++)
        _edgeRoute(
          60.0 + 40 * i,
          target: Offset(0, 100.0 * i),
          edgeDrawn: i.isEven,
        ),
    ];

    for (final brightness in _brightnesses) {
      final expected = brightness == Brightness.light
          ? [BlendMode.srcOver]
          : [BlendMode.srcOver, BlendMode.plus];
      for (final count in [1, 6]) {
        test('${brightness.name}: ${expected.length} for $count impulse(s), '
            'blended with ${expected.map((mode) => mode.name).join(', ')}', () {
          final field = _Field(
            brightness,
            routes(count),
            stagger: 0.04,
            ownObjects: true,
          )..tick(0.3);
          final calls = (field..tick(_midTravel)).paint();
          expect(field.timeline.impulses, hasLength(count));
          expect(
            calls.map((call) => call.memberName),
            List.filled(expected.length, #drawVertices),
          );
          final paints = [
            for (final call in calls) call.positionalArguments[2] as Paint,
          ];
          expect(paints.map((paint) => paint.blendMode), expected);

          // The other blend mode, an argument of the call, mixes the colour of
          // the paint into the vertices. With an opaque black paint, the
          // default, srcOver or plus there would lose the vertex colours.
          for (final (i, call) in calls.indexed) {
            expect(
              _showsVertexColours(
                call.positionalArguments[1] as BlendMode,
                paints[i].color,
              ),
              isTrue,
              reason: 'call $i replaces the colours of the mesh',
            );
          }

          final frame = _Frame(field, field.painter);
          for (final impulse in field.timeline.impulses) {
            expect(
              frame.points.alphaAt(impulse.head),
              closeTo(brightness == Brightness.light ? 1 : 0.9, 0.02),
              reason: 'the point of ${impulse.event.personId}',
            );
            expect(
              frame.fibres.alphaAt(
                impulse.route.pointAt(impulse.headDistance / 2),
              ),
              greaterThan(0.3),
              reason: 'the fibre of ${impulse.event.personId}',
            );
          }
        });
      }

      test('${brightness.name}: none without an active impulse', () {
        final empty = _Field(brightness, const [])..tick(0);
        expect(empty.paint(), isEmpty);

        final field = _Field(brightness, [_edgeRoute(100)])..tick(-1);
        expect(field.paint(), isEmpty, reason: 'planned');
        field.tick(_midTravel);
        expect(field.paint(), isNotEmpty);
        field.tick(1.6);
        expect(field.paint(), isNotEmpty, reason: 'the fibre is still going');
        field.tick(_end);
        expect(field.paint(), isEmpty, reason: 'over');
        field.tick(5);
        expect(field.paint(), isEmpty);
      });
    }

    test('light: rim under fibre under point', () {
      final frame = _Field(Brightness.light, [
        _freeRoute(),
      ]).frameAt(_midTravelOf300);
      expect(frame.rims, isNotEmpty);
      expect(frame.fibres, isNotEmpty);
      expect(frame.points, isNotEmpty);
      expect(
        frame.rims.order.reduce(math.max),
        lessThan(frame.fibres.order.reduce(math.min)),
      );
      expect(
        frame.fibres.order.reduce(math.max),
        lessThan(frame.points.order.reduce(math.min)),
      );
    });

    test('dark: the first holds the rim alone, the second all the light', () {
      final field = _Field(Brightness.dark, [_freeRoute()]);
      final frame = field.frameAt(_midTravelOf300);
      final first = frame.triangles.where((t) => t.isInRimRange);
      final second = frame.triangles.where((t) => !t.isInRimRange);
      expect(first, isNotEmpty);
      for (final vertex in first.expand((t) => t.vertices)) {
        expect(
          vertex.alpha == 0 || _isColour(vertex.rgb, field.look.rimColor),
          isTrue,
        );
        expect(
          (vertex.at - field.impulse.head).distance,
          lessThanOrEqualTo(4.6 + 0.7 + 0.01),
        );
      }
      expect(
        second
            .expand((t) => t.vertices)
            .where(
              (v) => v.alpha > 0 && _isColour(v.rgb, field.look.rimColor),
            ),
        isEmpty,
      );
      expect(frame.points, isNotEmpty);
      expect(frame.fibres, isNotEmpty);
      for (final shape in [...frame.points, ...frame.fibres]) {
        expect(shape.triangles.any((t) => t.isInRimRange), isFalse);
      }
    });
  });

  group('Activity point and rim', () {
    _inBothThemes('sit on the head with their radii and soft edges', (
      brightness,
    ) {
      final isLight = brightness == Brightness.light;
      final field = _Field(brightness, [_freeRoute()]);
      final frame = field.frameAt(_midTravelOf300);
      final head = field.impulse.head;
      final strength = isLight ? 1.0 : 0.9;
      final edge = isLight ? 0.7 : 0.8;

      expect(frame.points, isNotEmpty);
      for (final vertex in frame.points.vertices) {
        expect(
          (vertex.at - head).distance,
          lessThanOrEqualTo(3 + edge + 0.01),
        );
      }
      if (isLight) {
        // No other light shape has this colour.
        final ofColour = frame.vertices.where(
          (v) => v.alpha > 0 && _isColour(v.rgb, field.look.pointColor),
        );
        expect(ofColour, isNotEmpty);
        for (final vertex in ofColour) {
          expect((vertex.at - head).distance, lessThanOrEqualTo(3.71));
        }
      }
      for (var angle = 0.0; angle < 6.28; angle += 0.5) {
        final out = Offset.fromDirection(angle);
        for (final distance in [0.0, 1.5, 2.5]) {
          expect(
            frame.points.alphaAt(head + out * distance),
            closeTo(strength, 0.02),
          );
        }
        expect(frame.points.alphaAt(head + out * 3.1), greaterThan(0.05));
        for (final distance in [0.0, 3.0, 4.1]) {
          expect(
            frame.rims.alphaAt(head + out * distance),
            closeTo(1, 0.02),
          );
        }
        expect(frame.rims.alphaAt(head + out * 4.7), greaterThan(0.05));
        expect(frame.rims.alphaAt(head + out * 5.35), 0);
      }
    });

    _inBothThemes('appear in 0.14 s and are absorbed after the landing', (
      brightness,
    ) {
      final field = _Field(brightness, [_edgeRoute(100)])..tick(0);
      final strength = brightness == Brightness.light ? 1.0 : 0.9;
      for (final (time, phase) in [
        (0.1, 0.0),
        (0.16, 0.0),
        (0.23, 0.5),
        (0.30, 1.0),
        (_midTravel, 1.0),
        (_landing, 1.0),
        (1.01, 0.5),
        (1.11, 0.0),
        (1.3, 0.0),
      ]) {
        final frame = field.frameAt(time);
        expect(
          frame.points.maxAlpha,
          closeTo(strength * phase, phase == 0 ? 0 : 0.02),
          reason: 'point at $time s',
        );
        expect(
          frame.rims.maxAlpha,
          closeTo(phase, phase == 0 ? 0 : 0.02),
          reason: 'rim at $time s',
        );
      }
    });
  });

  group('Activity fibre and glow', () {
    const distances = [10.0, 30.0, 60.0, 100.0];

    _inBothThemes('fibre and wake have their strength and width', (
      brightness,
    ) {
      final field = _Field(brightness, [_freeRoute()]);
      final frame = field.frameAt(_midTravelOf300);
      final route = field.impulse.route;
      for (final d in distances) {
        final along = field.impulse.headDistance - d;
        final clear = _fibreClear(brightness, d);
        final centre = route.pointAt(along);
        final alpha = _fibreAlpha(brightness, d);
        expect(
          frame.fibres.alphaAt(centre),
          closeTo(alpha, 0.02),
          reason: '$d px behind the point',
        );
        for (final side in [1.0, -1.0]) {
          double alphaAt(double offset) => frame.fibres.alphaAt(
            centre + _normalAt(route, along) * (side * offset),
          );
          final reason = '$d px behind the point, side $side';
          if (brightness == Brightness.light) {
            final half = 0.6 + 0.4 * _wake(d);
            expect(alphaAt(half - 0.05), closeTo(alpha, 0.02), reason: reason);
            expect(alphaAt(half + 0.35), lessThan(0.8 * alpha), reason: reason);
            expect(alphaAt(clear - 0.25), greaterThan(0.01), reason: reason);
          } else {
            expect(alphaAt(clear - 1), greaterThan(_unlit), reason: reason);
          }
          expect(
            alphaAt(clear + 0.1),
            lessThanOrEqualTo(_unlit),
            reason: reason,
          );
        }
      }
    });

    test('light: glow around the fibre has its strength and width', () {
      final field = _Field(Brightness.light, [_freeRoute()]);
      final frame = field.frameAt(_midTravelOf300);
      final route = field.impulse.route;
      for (final d in distances) {
        final along = field.impulse.headDistance - d;
        final g = _wake(d);
        for (final side in [1.0, -1.0]) {
          double alphaAt(double offset) => frame.glows.alphaAt(
            route.pointAt(along) + _normalAt(route, along) * (side * offset),
          );
          final reason = '$d px behind the point, side $side';
          final flat = 1.2 + 1.4 * g;
          final clear = 3.2 + 4.0 * g;
          for (final offset in [0.0, flat / 2, flat - 0.1]) {
            expect(
              alphaAt(offset),
              closeTo(0.06 + 0.30 * g, 0.02),
              reason: reason,
            );
          }
          // Three quarters of the soft edge: over half of the light is gone.
          expect(
            alphaAt(flat + 0.75 * (clear - flat)),
            lessThan(0.5 * (0.06 + 0.30 * g)),
            reason: reason,
          );
          expect(
            alphaAt(flat + 0.5 * (clear - flat)),
            greaterThan(_unlit),
            reason: reason,
          );
          expect(
            alphaAt(clear + 0.1),
            lessThanOrEqualTo(_unlit),
            reason: reason,
          );
        }
      }
    });

    test('light: no fibre runs ahead of the point, glow stays in its width '
        'there', () {
      final field = _Field(Brightness.light, [_freeRoute()]);
      for (final time in [0.3, 0.45, 0.6, _midTravelOf300, 0.9]) {
        final frame = field.frameAt(time);
        final route = field.impulse.route;
        final headDistance = field.impulse.headDistance;
        expect(
          frame.fibres.alphaAt(route.pointAt(headDistance - 1)),
          greaterThan(0.5),
          reason: 'the fibre reaches the point at $time s',
        );
        for (final vertex in frame.fibres.vertices) {
          expect(
            _project(route, vertex.at).along,
            lessThanOrEqualTo(headDistance + 0.1),
            reason: 'fibre at $time s',
          );
        }
        var vertexAhead = false;
        for (final vertex in frame.glows.vertices) {
          final place = _project(route, vertex.at);
          final ahead = place.along - headDistance;
          if (ahead <= 0) continue;
          vertexAhead = true;
          expect(
            place.distance,
            lessThanOrEqualTo(3.2 + 4.0 * _wake(-ahead) + 0.1),
            reason: 'glow $ahead px ahead at $time s',
          );
        }
        expect(vertexAhead, isTrue);
      }
    });

    for (final (place, edgeDrawn) in [
      ('a free path', false),
      ('an edge', true),
    ]) {
      test('dark: the bright fibre ends in the point on $place, only glow '
          'runs ahead', () {
        final field = _Field(Brightness.dark, [
          if (edgeDrawn) _edgeRoute(300) else _freeRoute(),
        ]);
        for (final time in [0.3, 0.45, 0.6, _midTravelOf300, 0.9]) {
          final frame = field.frameAt(time);
          final route = field.impulse.route;
          final headDistance = field.impulse.headDistance;
          expect(
            frame.fibres.alphaAt(route.pointAt(headDistance - 1)),
            greaterThan(0.7),
            reason: 'the fibre reaches the point at $time s',
          );
          // Fibre and glow are one shape in one colour here, so what lies
          // ahead must be no brighter than the glow alone.
          var vertexAhead = false;
          for (final vertex in frame.fibres.vertices) {
            final nearest = _project(route, vertex.at);
            final ahead = nearest.along - headDistance;
            if (ahead <= 3.8) continue; // Within the point and its soft edge.
            vertexAhead = true;
            final g = _wake(-ahead);
            expect(
              vertex.alpha,
              lessThanOrEqualTo(
                (edgeDrawn ? 0.48 * g : 0.06 + 0.30 * g) + 0.012,
              ),
              reason: '$ahead px ahead at $time s',
            );
            expect(
              nearest.distance,
              lessThanOrEqualTo(3.2 + 4.3 * g + 0.1),
              reason: '$ahead px ahead at $time s',
            );
          }
          expect(vertexAhead, isTrue);
        }
      });
    }

    _inBothThemes('glow ahead of the point fades with the wake', (brightness) {
      final field = _Field(brightness, [_freeRoute()]);
      final frame = field.frameAt(_midTravelOf300);
      final route = field.impulse.route;
      final headDistance = field.impulse.headDistance;
      final light = brightness == Brightness.light ? frame.glows : frame.fibres;
      for (final ahead in [5.0, 8.0, 12.0, 16.0, 19.0]) {
        final g = _wake(-ahead);
        expect(
          light.alphaAt(route.pointAt(headDistance + ahead)),
          inInclusiveRange(0.30 * g - 0.01, 0.06 + 0.30 * g + 0.01),
          reason: '$ahead px ahead',
        );
      }
      for (final vertex in frame.vertices) {
        if (_project(route, vertex.at).along > headDistance + 19) {
          expect(vertex.alpha, lessThanOrEqualTo(0.01));
        }
      }
    });

    test('dark: on an edge that is drawn the glow ahead is the wake alone', () {
      final field = _Field(Brightness.dark, [_edgeRoute(300)]);
      void expectGlow(_Frame frame) {
        final impulse = field.impulse;
        for (final ahead in [5.0, 8.0, 12.0, 16.0, 19.0]) {
          expect(
            frame.fibres.alphaAt(
              impulse.route.pointAt(impulse.headDistance + ahead),
            ),
            // 0.01, and 0.002 for the rounding of an 8-bit alpha.
            closeTo(0.48 * _wake(-ahead), 0.012),
            reason: '$ahead px ahead',
          );
        }
      }

      expectGlow(field.frameAt(_midTravelOf300));
      field.timeline.translate(const Offset(40, 25));
      expectGlow(field.frameAt(_midTravelOf300));
    });

    _inBothThemes('the fibre fades out after the landing', (brightness) {
      final field = _Field(brightness, [_edgeRoute(100)])..tick(0);
      for (final (time, left) in [(_landing, 1.0), (1.285, 0.5)]) {
        final frame = field.frameAt(time);
        for (final d in [30.0, 50.0, 80.0]) {
          expect(
            frame.fibres.alphaAt(field.impulse.route.pointAt(100 - d)),
            closeTo(left * _fibreAlpha(brightness, d), 0.02),
            reason: '$d px before the arrival at $time s',
          );
        }
      }
    });

    _inBothThemes('a quiet fade takes point, rim, fibre and glow alike', (
      brightness,
    ) {
      const later = _midTravel + 0.09;
      List<double> alphas({required bool quiet}) {
        final field = _Field(brightness, [_edgeRoute(100)])
          ..tick(0)
          ..tick(_midTravel);
        if (quiet) field.timeline.setQuiet(true);
        final frame = field.frameAt(later);
        final route = field.impulse.route;
        final head = field.impulse.headDistance;
        return [
          frame.points.maxAlpha,
          frame.rims.maxAlpha,
          frame.fibres.alphaAt(route.pointAt(head - 20)),
          // The glow: in dark it is what runs ahead of the point.
          if (brightness == Brightness.light)
            frame.glows.alphaAt(route.pointAt(head - 20))
          else
            frame.fibres.alphaAt(route.pointAt(head + 6)),
        ];
      }

      final full = alphas(quiet: false);
      final fading = alphas(quiet: true);
      for (final (i, name) in ['point', 'rim', 'fibre', 'glow'].indexed) {
        expect(full[i], greaterThan(0.1), reason: name);
        expect(fading[i], closeTo(full[i] / 2, 0.01), reason: name);
      }
    });

    _inBothThemes('everything stays within the glow of the path or the '
        'outline', (brightness) {
      final field = _Field(brightness, [_freeRoute()])..tick(0);
      final widest = brightness == Brightness.light ? 7.2 : 7.5;
      final outlineClear = brightness == Brightness.light ? 2.1 : 4.5;
      var framesWithOutline = 0;
      // The flash is over at 0.46 s, this path is travelled in 1.1 s.
      for (var time = 0.5; time < 2; time += 1 / 30) {
        final frame = field.frameAt(time);
        final outline = field.timeline.outlines.firstOrNull;
        if (frame.outlines.isNotEmpty) framesWithOutline++;
        expect(frame.vertices, isNotEmpty);
        for (final vertex in frame.vertices) {
          final isByPath =
              _project(field.impulse.route, vertex.at).distance <=
              widest + 0.05;
          final isInOutline =
              outline != null &&
              (outline.shape.distanceTo(vertex.at) - outline.distance).abs() <=
                  outlineClear + 0.1;
          expect(
            isByPath || isInOutline,
            isTrue,
            reason: '${vertex.at} at $time s',
          );
        }
      }
      expect(framesWithOutline, greaterThan(10));
    });
  });

  group('Activity path under a name plate', () {
    _inBothThemes('nothing shows under a name plate', (brightness) {
      final bare = _edgeRoute(300);
      // Its edges are at samples of the path, and its middle is halfway.
      final middle = bare.samples.length ~/ 2;
      final plate = Rect.fromLTRB(
        bare.samples[middle - 6].dx,
        -10,
        bare.samples[middle + 6].dx,
        10,
      );
      final route = _edgeRoute(300, plates: [plate]);
      final field = _Field(brightness, [route])..tick(0);

      // The point before the plate, under it and past it.
      for (final time in [0.62, _midTravelOf300, 0.9]) {
        final frame = field.frameAt(time);
        final path = [...frame.fibres, ...frame.glows];
        final head = field.impulse.head;
        for (final vertex in path.vertices) {
          if (vertex.at.dx > plate.left + 0.01 &&
              vertex.at.dx < plate.right - 0.01) {
            expect(vertex.alpha, 0, reason: '${vertex.at} at $time s');
          }
        }
        final isUnderPlate = plate.contains(head);
        expect(isUnderPlate, time == _midTravelOf300, reason: 'fixture');
        expect(frame.points.litVertices, isUnderPlate ? isEmpty : isNotEmpty);
        expect(frame.rims.litVertices, isUnderPlate ? isEmpty : isNotEmpty);

        expect(path.alphaAt(Offset(plate.left - 12, 0)), greaterThan(0.2));
        if (time == 0.9) {
          expect(path.alphaAt(Offset(plate.right + 12, 0)), greaterThan(0.2));
        }
      }
    });
  });

  group('Activity sender flash', () {
    for (final (place, haloRadius) in [('body', null), ('online halo', 27.0)]) {
      final source = ConstellationActivityCircle(
        centre: _sourceCentre(100),
        radius: haloRadius ?? _bodyRadius,
      );
      _Field fieldOf(Brightness brightness) => _Field(brightness, [
        _edgeRoute(100, sourceHaloRadius: haloRadius),
      ], source: source);

      _inBothThemes('a thin line 3 to 4.5 px outside the $place', (
        brightness,
      ) {
        final field = fieldOf(brightness)..tick(0);
        final peak = brightness == Brightness.light ? 0.30 : 0.50;
        final out = Offset.fromDirection(
          (field.routes.single.departure - source.centre).direction,
        );
        for (final time in [0.1, 0.23, 0.35, 0.4]) {
          final frame = field.frameAt(time);
          // It swells until 0.23 s and fades from there.
          expect(
            frame.flashes.maxAlpha,
            time == 0.23
                ? closeTo(peak, 0.02)
                : inExclusiveRange(_unlit, peak - 0.02),
            reason: 'at $time s',
          );
          for (final vertex in frame.flashes.litVertices) {
            expect(_isColour(vertex.rgb, field.look.flashColor), isTrue);
          }

          double alphaAt(double distance) => frame.flashes.alphaAt(
            source.centre + out * (source.radius + distance),
          );
          final line = _profile(alphaAt, from: -1, to: 9);
          expect(line.centre, inInclusiveRange(2.95, 4.55));
          for (final side in [1, -1]) {
            expect(
              alphaAt(line.centre + side * 0.5),
              greaterThan(0.85 * line.peak),
            );
            expect(
              alphaAt(line.centre + side * 1.05),
              inExclusiveRange(_unlit, 0.8 * line.peak),
            );
            expect(
              alphaAt(line.centre + side * 1.6),
              lessThanOrEqualTo(_unlit),
            );
          }
        }
      });

      _inBothThemes('gathers toward the departure point from the $place', (
        brightness,
      ) {
        final field = fieldOf(brightness)..tick(0);
        final departure =
            (field.routes.single.departure - source.centre).direction;
        double spanAt(double time) {
          final turns = [
            for (final vertex in field.frameAt(time).flashes.litVertices)
              _turn((vertex.at - source.centre).direction - departure),
          ];
          final first = turns.reduce(math.min);
          final last = turns.reduce(math.max);
          expect(first, lessThan(0));
          expect(last, greaterThan(0));
          expect(first + last, closeTo(0, 0.2), reason: 'centred at $time s');
          return last - first;
        }

        final early = spanAt(0.10);
        expect(spanAt(0.35), lessThan(early - 0.1));
      });
    }

    _inBothThemes('shows only until 0.46 s', (brightness) {
      final field = _Field(
        brightness,
        [_edgeRoute(100)],
        source: ConstellationActivityCircle(
          centre: _sourceCentre(100),
          radius: _bodyRadius,
        ),
      );
      for (final (time, isLit) in [
        (0.0, false),
        (0.05, true),
        (0.42, true),
        (0.46, false),
        (0.5, false),
        (0.7, false),
      ]) {
        final frame = field.frameAt(time);
        expect(
          frame.flashes.litVertices,
          isLit ? isNotEmpty : isEmpty,
          reason: 'at $time s',
        );
        // Nothing around the sender away from the path either.
        if (!isLit) {
          final source = field.source!;
          for (final vertex in frame.vertices) {
            expect(
              _project(field.impulse.route, vertex.at).distance,
              lessThan(8),
              reason: '${vertex.at - source.centre} at $time s',
            );
          }
        }
      }
    });
  });

  group('Activity object outline', () {
    test('light: strength and width at the contact, thinner far from it', () {
      final field = _Field(Brightness.light, [_edgeRoute(100)])..tick(0);
      final frame = field.frameAt(_landing);
      final shape = field.outline.shape;
      final contact = field.impulse.route.litAngle;

      final near = _outlineAcross(frame, shape, contact);
      expect(near.profile.peak, closeTo(0.70, 0.02));
      for (final side in [1, -1]) {
        double at(double offset) =>
            near.alphaAt(near.profile.centre + side * offset);
        expect(at(1.1), closeTo(0.70, 0.02));
        expect(at(1.65), inExclusiveRange(0.05, 0.6));
        expect(at(2.2), lessThanOrEqualTo(_unlit));
      }

      // At the spread limit it is full to 0.7 px and clear at 1.6 px. The
      // strength is zero there, so the widths are read as near to it as the
      // light can be measured, relative to the peak.
      final spread = _spreadOf(field.outline, contact);
      List<double> across(double part, double offset) => [
        for (final turn in [part * spread, -part * spread])
          if (_outlineAcross(frame, shape, contact + turn) case final far)
            for (final side in [1, -1])
              far.alphaAt(far.profile.centre + side * offset) /
                  far.profile.peak,
      ];
      for (final alpha in across(0.8, 0.6)) {
        expect(alpha, greaterThan(0.9));
      }
      for (final alpha in across(0.8, 1.1)) {
        expect(alpha, inExclusiveRange(0.2, 0.8));
      }
      for (final alpha in across(0.8, 1.9)) {
        expect(alpha, lessThan(0.02));
      }

      // This near to the limit the strength falls by up to a half from one row
      // of vertices to the next. Inside a triangle that skews a reading, in
      // opposite ways on the two sides and at the two ends: the mean is right.
      double at(double offset) =>
          across(0.9, offset).reduce((a, b) => a + b) / 4;
      expect(at(0.68), greaterThan(0.95), reason: 'full to 0.7 px');
      // Halfway down the soft edge, which is at 1.15 px.
      expect(at(1.05), greaterThan(0.5));
      expect(at(1.25), lessThan(0.5));
      expect(at(1.5), greaterThan(0.02), reason: 'not yet clear');
      expect(at(1.7), lessThan(0.02), reason: 'clear at 1.6 px');
    });

    test('dark: strength, shoulder and width at the contact', () {
      final field = _Field(Brightness.dark, [_edgeRoute(100)])..tick(0);
      final frame = field.frameAt(_landing);
      final line = _outlineAcross(
        frame,
        field.outline.shape,
        field.impulse.route.litAngle,
      );
      expect(line.profile.peak, closeTo(0.75, 0.02));
      for (final side in [1, -1]) {
        double at(double offset) =>
            line.alphaAt(line.profile.centre + side * offset);
        expect(at(1.2), closeTo(0.21, 0.025));
        expect(at(2.8), inExclusiveRange(0.02, 0.19));
        expect(at(4.6), lessThanOrEqualTo(_unlit));
      }
    });

    _inBothThemes('spans both sides of the contact up to the spread limit', (
      brightness,
    ) {
      // Wherever the route puts its lit contact, the outline is around it, also
      // with a name plate over the arrival.
      final plate = Rect.fromCenter(
        center: const Offset(-_bodyRadius, 0),
        width: 6,
        height: 8,
      );
      final withPlate = _edgeRoute(100, plates: [plate]);
      final strength = brightness == Brightness.light ? 0.70 : 0.75;
      for (final route in [_edgeRoute(100), withPlate]) {
        final field = _Field(brightness, [route])..tick(0);
        for (final time in [0.82, _landing, 1.2, 1.5]) {
          final frame = field.frameAt(time);
          final outline = field.outline;
          final limit = _spreadOf(outline, route.litAngle);
          final turns = <double>[];
          for (final vertex in frame.outlines.vertices) {
            final turn = _turn(
              (vertex.at - outline.shape.centre).direction - route.litAngle,
            );
            if (turn.abs() > limit + 0.001) {
              expect(vertex.alpha, 0, reason: '$turn rad off at $time s');
            } else if (vertex.alpha > 0) {
              turns.add(turn);
            }
          }
          expect(turns, isNotEmpty);
          for (final part in [-0.7, -0.4, 0.0, 0.4, 0.7]) {
            final angle = route.litAngle + part * limit;
            expect(
              _outlineAcross(frame, outline.shape, angle).profile.peak,
              closeTo(strength * outline.strengthAt(angle), 0.02),
              reason: '${part * limit} rad off at $time s',
            );
          }
        }
      }
    });

    for (final (name, routeTo) in [
      ('circle', () => _edgeRoute(100)),
      ('rounded rectangle', _rectRoute),
    ]) {
      _inBothThemes('follows a $name and moves outward', (brightness) {
        final route = routeTo();
        final field = _Field(brightness, [route])..tick(0);
        var previous = 0.0;
        for (final time in [0.80, 0.85, _landing, 1.0, 1.2, 1.4, 1.55]) {
          final frame = field.frameAt(time);
          final outline = field.outline;
          final limit = _spreadOf(outline, route.litAngle);
          final strength = brightness == Brightness.light ? 0.70 : 0.75;
          var measured = 0;
          for (var part = -0.8; part <= 0.81; part += 0.1) {
            final angle = route.litAngle + part * limit;
            if (strength * outline.strengthAt(angle) < 0.03) continue;
            measured++;
            final centre = _outlineAcross(
              frame,
              outline.shape,
              angle,
            ).profile.centre;
            expect(
              centre,
              closeTo(outline.distance, 0.5),
              reason: '${part * limit} rad off at $time s',
            );
            expect(centre, lessThanOrEqualTo(6.05));
          }
          expect(measured, greaterThan(4));

          final atContact = _outlineAcross(
            frame,
            outline.shape,
            route.litAngle,
          ).profile.centre;
          expect(atContact, greaterThan(previous), reason: 'at $time s');
          if (previous == 0) expect(atContact, closeTo(2.5, 0.2));
          previous = atContact;
        }
      });
    }

    _inBothThemes('of a selected object is weaker and outside its ring', (
      brightness,
    ) {
      const ring = ConstellationActivityCircle(
        centre: Offset.zero,
        radius: 28,
      );
      final field = _Field(brightness, [
        _edgeRoute(108, selectionRingRadius: ring.radius),
      ])..tick(0);
      expect(field.routes.single.length, closeTo(100, 0.01), reason: 'fixture');

      void expectOutline(_Frame frame, Offset moved) {
        final line = _outlineAcross(
          frame,
          ring.translate(moved),
          math.pi,
        ).profile;
        expect(
          line.peak,
          closeTo(brightness == Brightness.light ? 0.42 : 0.45, 0.02),
        );
        expect(line.centre, closeTo(field.outline.distance, 0.5));
      }

      final landed = field.frameAt(_landing);
      expectOutline(landed, Offset.zero);

      // The others keep their strength.
      final route = field.impulse.route;
      expect(
        landed.points.maxAlpha,
        closeTo(brightness == Brightness.light ? 1 : 0.9, 0.02),
      );
      expect(
        landed.fibres.alphaAt(route.pointAt(70)),
        closeTo(_fibreAlpha(brightness, 30), 0.02),
      );
      if (brightness == Brightness.light) {
        expect(
          landed.glows.alphaAt(route.pointAt(70)),
          closeTo(0.06 + 0.30 * _wake(30), 0.02),
        );
      }

      const moved = Offset(40, 25);
      field.timeline.translate(moved);
      expectOutline(field.frameAt(_landing), moved);
    });

    for (final (sides, second) in [
      ('opposite sides', 0.0),
      ('neighbouring sides', math.pi - 0.9),
    ]) {
      _inBothThemes('is one for two arrivals from $sides', (brightness) {
        final field = _Field(brightness, [
          _edgeRoute(100),
          _edgeRoute(100, from: second),
        ], stagger: 0.4)..tick(0);
        // The second one lands while the first outline is still leaving.
        final frame = (field..tick(0.4)).frameAt(0.4 + _landing);
        final outline = field.outline;
        final strength = brightness == Brightness.light ? 0.70 : 0.75;
        var measured = 0;
        for (var angle = 0.0; angle < 2 * math.pi; angle += 0.1) {
          final alpha = strength * outline.strengthAt(angle);
          final onLine =
              outline.shape.centre +
              Offset.fromDirection(angle, _bodyRadius + outline.distance);
          expect(
            frame.outlines.alphaAt(onLine),
            closeTo(alpha, 0.03),
            reason: 'at $angle rad',
          );
          if (alpha < 0.05) continue;
          measured++;
          final line = _outlineAcross(frame, outline.shape, angle).profile;
          expect(line.peak, closeTo(alpha, 0.03), reason: 'at $angle rad');
          expect(line.centre, closeTo(outline.distance, 0.5));
        }
        expect(measured, greaterThan(10));
        for (final contact in [math.pi, second]) {
          expect(outline.strengthAt(contact), greaterThan(0.4));
        }
      });
    }

    _inBothThemes('is left out after an earlier unread pulse', (brightness) {
      final field = _Field(brightness, [_edgeRoute(100)])..tick(0);
      field.timeline.unreadPulse('B1', at: _sec(_t0 + 0.3));
      for (final time in [0.85, _landing, 1.05]) {
        final frame = field.frameAt(time);
        expect(frame.points.maxAlpha, greaterThan(0.2));
        expect(
          frame.fibres.alphaAt(field.impulse.route.pointAt(40)),
          greaterThan(0.2),
        );
        for (final vertex in frame.vertices) {
          expect(
            _project(field.impulse.route, vertex.at).distance,
            lessThan(7.6),
            reason: 'only the path is lit at $time s',
          );
        }
        // An outline this close to the end of the path would pass for it.
        expect(frame.outlines.litVertices, isEmpty);
      }
    });
  });

  test('Activity mesh keeps its buffers from frame to frame', () {
    for (final brightness in _brightnesses) {
      final field = _Field(brightness, [
        _edgeRoute(100),
        _freeRoute(),
      ], ownObjects: true)..tick(0);
      List<TypedData> buffers() => [
        field.painter.mesh.positions,
        field.painter.mesh.colors,
        field.painter.mesh.indices,
      ];

      // The paths grow, the flash goes, the first outline comes.
      field
        ..tick(0.1)
        ..paint();
      final first = buffers();
      final firstPositions = Float32List.fromList(
        field.painter.mesh.positions,
      );
      for (var i = 1; i <= 60; i++) {
        final frame = field.frameAt(0.1 + i / 60);
        expect(field.timeline.impulses, hasLength(2));
        expect(frame.vertices, isNotEmpty);
        for (final (at, buffer) in buffers().indexed) {
          expect(buffer, same(first[at]), reason: 'buffer $at, frame $i');
        }
      }
      expect(
        field.painter.mesh.positions,
        isNot(orderedEquals(firstPositions)),
      );
    }
  });

  group('Activity painter repaint', () {
    testWidgets('once for each tick of an impulse, without a rebuild', (
      tester,
    ) async {
      final field = _Field(Brightness.light, [_edgeRoute(100)]);
      final counting = _CountingPainter(field.painter);
      var builds = 0;
      await tester.pumpWidget(
        Builder(
          builder: (_) {
            builds++;
            return CustomPaint(painter: counting, size: Size.infinite);
          },
        ),
      );
      expect(counting.paints, 1);

      // Idle, with a start still ahead.
      for (final time in [-0.5, -0.3]) {
        field.tick(time);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pump();
      }
      expect(counting.paints, 1);

      var paints = 1;
      for (final time in [0.0, 0.2, 0.4, _midTravel, _landing, 1.3, _end]) {
        field.tick(time);
        await tester.pump();
        expect(counting.paints, ++paints, reason: 'at $time s');
        if (time == _midTravel) {
          expect(
            _Frame(field, field.painter).points.alphaAt(field.impulse.head),
            closeTo(1, 0.02),
          );
        }
      }

      // Over.
      for (final time in [1.8, 2.5]) {
        field.tick(time);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pump();
      }
      expect(counting.paints, paints);
      expect(builds, 1);
    });

    test('a new painter repaints for another timeline or look only', () {
      final field = _Field(Brightness.light, [_edgeRoute(100)]);
      final other = _Field(Brightness.dark, [_edgeRoute(100)]);
      ConstellationActivityPainter painter({
        ConstellationActivityTimeline? timeline,
        ConstellationActivityLook? look,
      }) => ConstellationActivityPainter(
        timeline: timeline ?? field.timeline,
        look: look ?? field.look,
      );

      expect(painter().shouldRepaint(field.painter), isFalse);
      expect(
        painter(timeline: other.timeline).shouldRepaint(field.painter),
        isTrue,
      );
      expect(painter(look: other.look).shouldRepaint(field.painter), isTrue);
    });
  });
}

/// Counts the paints of [inner] and leaves everything else to it.
final class _CountingPainter extends CustomPainter {
  _CountingPainter(this.inner);

  final CustomPainter inner;
  int paints = 0;

  @override
  void addListener(VoidCallback listener) => inner.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => inner.removeListener(listener);

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    inner.paint(canvas, size);
  }

  @override
  bool shouldRepaint(_CountingPainter oldDelegate) =>
      inner.shouldRepaint(oldDelegate.inner);
}
