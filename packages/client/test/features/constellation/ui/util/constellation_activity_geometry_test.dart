import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/constellation/ui/util/constellation_activity_geometry.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_presence_halo_layer.dart';

// All coordinates are viewport logical pixels, y down. Angles are
// `atan2(dy, dx)` in radians: 0 is right, 90 degrees is down.

const _source = Offset.zero;
const _target = Offset(200, 0);
const _radius = 20.0;

/// Far from everything, so its edges never matter unless a test says so.
const _wideViewport = Rect.fromLTRB(-5000, -5000, 5000, 5000);

ConstellationActivityCircle _circle(Offset centre, [double radius = _radius]) =>
    ConstellationActivityCircle(centre: centre, radius: radius);

/// The route between two radius-20 circles 200 px apart, unless told otherwise.
ConstellationActivityRoute? _routeOrNull({
  Offset from = _source,
  double fromRadius = _radius,
  Offset to = _target,
  double toRadius = _radius,
  ConstellationActivityShape? target,
  Rect viewport = _wideViewport,
  List<ConstellationActivityCircle> otherBodies = const [],
  List<Rect> plates = const [],
  bool edgeDrawn = false,
  double? selectionRingRadius,
  double? sourceHaloRadius,
}) => constellationActivityRoute(
  source: _circle(from, fromRadius),
  target: target ?? _circle(to, toRadius),
  viewport: viewport,
  otherBodies: otherBodies,
  plates: plates,
  edgeDrawn: edgeDrawn,
  selectionRingRadius: selectionRingRadius,
  sourceHaloRadius: sourceHaloRadius,
);

ConstellationActivityRoute _route({
  Offset from = _source,
  double fromRadius = _radius,
  Offset to = _target,
  double toRadius = _radius,
  ConstellationActivityShape? target,
  Rect viewport = _wideViewport,
  List<ConstellationActivityCircle> otherBodies = const [],
  List<Rect> plates = const [],
  bool edgeDrawn = false,
  double? selectionRingRadius,
  double? sourceHaloRadius,
}) {
  final route = _routeOrNull(
    from: from,
    fromRadius: fromRadius,
    to: to,
    toRadius: toRadius,
    target: target,
    viewport: viewport,
    otherBodies: otherBodies,
    plates: plates,
    edgeDrawn: edgeDrawn,
    selectionRingRadius: selectionRingRadius,
    sourceHaloRadius: sourceHaloRadius,
  );
  expect(route, isNotNull, reason: 'there is room for a route');
  return route!;
}

/// Signed distance of [p] from the line [from] → [to].
double _offLine(Offset p, {Offset from = _source, Offset to = _target}) {
  final d = to - from;
  final v = p - from;
  return (d.dx * v.dy - d.dy * v.dx) / d.distance;
}

Offset _farthest(
  ConstellationActivityRoute route, {
  Offset from = _source,
  Offset to = _target,
}) => route.samples.reduce(
  (a, b) =>
      _offLine(b, from: from, to: to).abs() >
          _offLine(a, from: from, to: to).abs()
      ? b
      : a,
);

/// Signed bow of the route: how far its farthest sample is off the line.
double _bow(
  ConstellationActivityRoute route, {
  Offset from = _source,
  Offset to = _target,
}) => _offLine(
  _farthest(route, from: from, to: to),
  from: from,
  to: to,
);

/// +1 when the default route from left to right bows towards positive y,
/// -1 when it bows the other way. Which one it is, is free; the obstacles of
/// the examples below are placed relative to it.
double _defaultSide() => _bow(_route()).sign;

/// A plate given with positive y on the default side.
Rect _plate(double left, double top, double right, double bottom) {
  final s = _defaultSide();
  return Rect.fromPoints(Offset(left, top * s), Offset(right, bottom * s));
}

/// A body given with positive y on the default side.
ConstellationActivityCircle _body(double x, double y, double radius) =>
    _circle(Offset(x, y * _defaultSide()), radius);

/// The bow with the default side counted as positive.
double _relativeBow(ConstellationActivityRoute route) =>
    _bow(route) * _defaultSide();

double _plateClearance(Offset p, Rect plate) {
  final dx = math.max(plate.left - p.dx, p.dx - plate.right);
  final dy = math.max(plate.top - p.dy, p.dy - plate.bottom);
  return dx <= 0 && dy <= 0
      ? math.max(dx, dy)
      : Offset(math.max(dx, 0), math.max(dy, 0)).distance;
}

double _bodyClearance(Offset p, ConstellationActivityCircle body) =>
    (p - body.centre).distance - body.radius;

bool _under(Offset p, Rect plate) => _plateClearance(p, plate) < 0;

bool _inside(Offset p, ConstellationActivityCircle body) =>
    _bodyClearance(p, body) < 0;

Matcher _near(Offset expected, [double tolerance = 0.5]) => predicate<Offset>(
  (p) => (p - expected).distance <= tolerance,
  'within $tolerance px of $expected',
);

double _rad(num degrees) => degrees * math.pi / 180;

/// [angle] is [degrees], whatever the number of full turns.
void _expectAngle(double angle, double degrees, {String? reason}) {
  final diff = angle - _rad(degrees);
  expect(
    math.atan2(math.sin(diff), math.cos(diff)) * 180 / math.pi,
    closeTo(0, 0.1),
    reason: '${reason ?? ''} expected $degrees°, got ${angle * 180 / math.pi}°',
  );
}

/// Every sample has the strength its distance from the obstacles asks for.
void _expectFadeMatchesClearance(
  ConstellationActivityRoute route, {
  List<ConstellationActivityCircle> otherBodies = const [],
  List<Rect> plates = const [],
}) {
  const eps = 0.01; // no opinion on rounding exactly at a limit
  expect(route.strengths, hasLength(route.samples.length));
  for (var i = 0; i < route.samples.length; i++) {
    final p = route.samples[i];
    final bodies = [for (final b in otherBodies) _bodyClearance(p, b)];
    final labels = [for (final r in plates) _plateClearance(p, r)];
    final all = [...bodies, ...labels];
    final reason = 'sample $p, bodies $bodies, plates $labels';
    if (all.any((c) => c <= 0)) {
      expect(route.strengths[i], closeTo(0, 0.001), reason: reason);
    } else if (bodies.every((c) => c >= 5) && labels.every((c) => c >= 3)) {
      expect(route.strengths[i], closeTo(1, 0.001), reason: reason);
    } else if (all.every((c) => c > eps) &&
        (bodies.any((c) => c < 5 - eps) || labels.any((c) => c < 3 - eps))) {
      expect(
        route.strengths[i],
        allOf(greaterThan(0), lessThan(1)),
        reason: reason,
      );
    }
  }
}

/// Strength rises with [clearance] among the samples inside the fade band.
void _expectStrengthRises(
  ConstellationActivityRoute route,
  double Function(Offset) clearance, {
  required double band,
}) {
  final inBand =
      [
          for (var i = 0; i < route.samples.length; i++)
            (
              clearance: clearance(route.samples[i]),
              strength: route.strengths[i],
            ),
        ].where((s) => s.clearance > 0.05 && s.clearance < band - 0.05).toList()
        ..sort((a, b) => a.clearance.compareTo(b.clearance));
  expect(
    inBand.last.clearance - inBand.first.clearance,
    greaterThan(band / 4),
    reason: 'the route must be sampled at several depths of the fade',
  );
  for (var i = 1; i < inBand.length; i++) {
    // Symmetric layouts give pairs of samples at the same distance.
    if (inBand[i].clearance - inBand[i - 1].clearance < 0.001) continue;
    expect(
      inBand[i].strength,
      greaterThan(inBand[i - 1].strength),
      reason: '${inBand[i - 1]} then ${inBand[i]}',
    );
  }
}

void main() {
  group('free route without obstacles', () {
    test('is the gentle curve with its control point in the middle', () {
      final route = _route();
      // Quadratic curve (0,0), (100, ±32), (200,0): x = 200t, y = ±64t(1-t).
      final side = _defaultSide();
      for (final p in route.samples) {
        final t = p.dx / 200;
        expect(p.dy * side, closeTo(64 * t * (1 - t), 0.5), reason: '$p');
      }
      expect(_farthest(route).dx, closeTo(100, 5));
      expect(_bow(route).abs(), closeTo(16, 0.5));
    });

    test('has the same bend in any direction of travel', () {
      for (final to in const [
        Offset(-200, 0),
        Offset(0, 200),
        Offset(0, -200),
        Offset(120, -160),
      ]) {
        final route = _route(to: to);
        expect(
          _bow(route, to: to).abs(),
          closeTo(16, 0.5),
          reason: 'towards $to',
        );
        expect(
          (_farthest(route, to: to) - to / 2).distance,
          closeTo(16, 1),
          reason: 'the bend towards $to is in the middle',
        );
      }
    });

    test('keeps a minimum bend when short and a maximum bend when long', () {
      const near = Offset(40, 0);
      expect(
        _bow(_route(fromRadius: 8, to: near, toRadius: 8), to: near).abs(),
        closeTo(4, 0.5),
      );
      const far = Offset(800, 0);
      expect(_bow(_route(to: far), to: far).abs(), closeTo(32, 0.5));
    });
  });

  group('drawn edge', () {
    test('is followed as a straight line under a plate and through a body', () {
      const plate = Rect.fromLTRB(40, -10, 70, 10);
      final body = _circle(const Offset(130, 0), 15);
      final route = _route(
        edgeDrawn: true,
        plates: const [plate],
        otherBodies: [body],
      );
      for (final p in route.samples) {
        expect(p.dy, closeTo(0, 0.01));
      }
      expect(route.departure, _near(const Offset(23, 0)));
      expect(route.arrival, _near(const Offset(177, 0)));
      expect(route.length, closeTo(154, 0.5));
      expect(route.samples.any((p) => _under(p, plate)), isTrue);
      expect(route.samples.any((p) => _inside(p, body)), isTrue);
    });

    test('is straight at any slope, also next to the viewport edge', () {
      const to = Offset(120, 160);
      final route = _route(
        to: to,
        edgeDrawn: true,
        viewport: const Rect.fromLTRB(-30, -30, 62, 190),
      );
      for (final p in route.samples) {
        expect(_offLine(p, to: to), closeTo(0, 0.01));
      }
    });
  });

  group('free route around obstacles', () {
    test('leaves the default side when a plate lies there', () {
      final plate = _plate(60, 4, 140, 60);
      final route = _route(plates: [plate]);
      expect(route.samples.where((p) => _under(p, plate)), isEmpty);
      expect(_relativeBow(route), closeTo(-16, 0.5));
    });

    test('passes under a plate rather than through a body', () {
      // Every curve on the negative side meets a body, every curve on the
      // default side is under the plate for a long way.
      final plate = _plate(50, 4, 130, 100);
      final bodies = [
        _body(90, -20, 20),
        _body(90, -70, 25),
      ];
      final route = _route(plates: [plate], otherBodies: bodies);
      expect(route.samples.any((p) => _under(p, plate)), isTrue);
      for (final body in bodies) {
        expect(route.samples.where((p) => _inside(p, body)), isEmpty);
      }
    });

    test('bows wider for a bigger body and prefers the default side', () {
      for (final (radius, bow) in [(20.0, 32.0), (40.0, 57.6), (60.0, 83.2)]) {
        final route = _route(
          otherBodies: [_circle(const Offset(100, 0), radius)],
        );
        expect(
          _relativeBow(route),
          closeTo(bow, 0.5),
          reason: 'middle body of radius $radius',
        );
      }
    });

    test('moves its bend towards the source to slip past late plates', () {
      const plates = [
        Rect.fromLTRB(148, 17, 152, 200),
        Rect.fromLTRB(148, -200, 152, -17),
      ];
      final route = _route(plates: plates);
      expect(_relativeBow(route), closeTo(16, 0.5));
      expect(_farthest(route).dx, closeTo(75, 2));
      for (final plate in plates) {
        expect(
          route.samples.where((p) => _under(p, plate.inflate(6))),
          isEmpty,
        );
      }
    });

    test('bends more in the middle rather than shifting the bend', () {
      // Both an off-centre gentle bend (0.4 + 0.5) and a centred stronger one
      // (0.8) slip past these plates; the stronger one is cheaper.
      const plates = [
        Rect.fromLTRB(120, 20.5, 124, 22),
        Rect.fromLTRB(120, -22, 124, -20.5),
      ];
      final route = _route(plates: plates);
      expect(_relativeBow(route), closeTo(32, 0.5));
      expect(_farthest(route).dx, closeTo(100, 5));
    });

    test('keeps 6 px between the curve and a plate', () {
      expect(
        _relativeBow(_route(plates: [_plate(80, 20, 120, 40)])),
        closeTo(-16, 0.5),
      );
      expect(
        _relativeBow(_route(plates: [_plate(80, 24, 120, 44)])),
        closeTo(16, 0.5),
      );
    });

    test('keeps 6 px between the curve and another body', () {
      expect(
        _relativeBow(_route(otherBodies: [_body(100, 40, 20)])),
        closeTo(-16, 0.5),
      );
      expect(
        _relativeBow(_route(otherBodies: [_body(100, 47, 20)])),
        closeTo(16, 0.5),
      );
    });

    test('ignores a plate that is met only inside an end body', () {
      final free = _route();
      for (final plate in [_plate(190, 8, 198, 12), _plate(2, 8, 10, 12)]) {
        final route = _route(plates: [plate]);
        expect(_relativeBow(route), closeTo(16, 0.5), reason: '$plate');
        expect(_farthest(route).dx, closeTo(_farthest(free).dx, 1));
      }
    });

    test('prefers an early plate to one in the last third', () {
      final late = _plate(140, 8, 150, 200);
      final early = _plate(50, -200, 60, -8);
      final route = _route(plates: [late, early]);
      expect(_relativeBow(route), isNegative);
      expect(route.samples.any((p) => _under(p, early)), isTrue);
      expect(route.samples.where((p) => _under(p, late)), isEmpty);
    });

    test('turns away from a viewport edge near the middle of the curve', () {
      for (final to in const [
        Offset(200, 0),
        Offset(-200, 0),
        Offset(0, 200),
        Offset(0, -200),
      ]) {
        final free = _bow(_route(to: to), to: to);
        // Unit vector from the line towards the side the default bows to.
        final d = to / to.distance;
        final out = Offset(-d.dy, d.dx) * free.sign;

        // A viewport that ends [px] from the line on that side.
        Rect endingAt(double px) {
          final edge = out * px;
          return Rect.fromLTRB(
            out.dx < -0.5 ? edge.dx : -1000,
            out.dy < -0.5 ? edge.dy : -1000,
            out.dx > 0.5 ? edge.dx : 1000,
            out.dy > 0.5 ? edge.dy : 1000,
          );
        }

        double bowIn(Rect viewport) => _bow(
          _route(to: to, viewport: viewport),
          to: to,
        );

        expect(
          bowIn(endingAt(20)),
          closeTo(-free, 0.5),
          reason: 'towards $to, curve ends 4 px from the edge',
        );
        expect(
          bowIn(endingAt(10)),
          closeTo(-free, 0.5),
          reason: 'towards $to, curve would leave the viewport',
        );
        expect(
          bowIn(endingAt(30)),
          closeTo(free, 0.5),
          reason: 'towards $to, curve has room',
        );
      }
    });

    test('goes a long way under a plate to stay off the viewport edge', () {
      final side = _defaultSide();
      final plate = _plate(40, -300, 110, -4);
      final route = _route(
        plates: [plate],
        viewport: side > 0
            ? const Rect.fromLTRB(-1000, -1000, 1000, 20)
            : const Rect.fromLTRB(-1000, -20, 1000, 1000),
      );
      expect(_relativeBow(route), closeTo(-16, 0.5));
      expect(route.samples.any((p) => _under(p, plate)), isTrue);
    });

    test('stays finite and short on 200 random layouts', () {
      final random = math.Random(20261227);
      double between(double a, double b) => a + random.nextDouble() * (b - a);
      for (var n = 0; n < 200; n++) {
        final from = Offset(between(0, 800), between(0, 600));
        final distance = n.isEven ? between(50, 90) : between(50, 700);
        final to =
            from + Offset.fromDirection(between(-math.pi, math.pi), distance);
        final otherBodies = [
          for (var i = random.nextInt(8); i > 0; i--)
            _circle(
              Offset.lerp(from, to, random.nextDouble())! +
                  Offset(between(-90, 90), between(-90, 90)),
              between(6, 40),
            ),
        ];
        final plates = [
          for (var i = random.nextInt(8); i > 0; i--)
            Rect.fromCenter(
              center:
                  Offset.lerp(from, to, random.nextDouble())! +
                  Offset(between(-90, 90), between(-90, 90)),
              width: between(20, 120),
              height: between(10, 30),
            ),
        ];
        final route = _route(
          from: from,
          fromRadius: between(6, 20),
          to: to,
          target: n % 3 == 0
              ? ConstellationActivityRoundedRect(
                  rect: Rect.fromCenter(center: to, width: 28, height: 24),
                  cornerRadius: 6,
                )
              : _circle(to, between(6, 20)),
          viewport: const Rect.fromLTRB(0, 0, 800, 600),
          otherBodies: otherBodies,
          plates: plates,
        );
        final reason = 'layout $n, $from to $to';
        expect(route.samples.length, greaterThan(1), reason: reason);
        for (final p in route.samples) {
          expect(p.isFinite, isTrue, reason: reason);
        }
        expect(route.length.isFinite, isTrue, reason: reason);
        var walked = 0.0;
        for (var i = 1; i < route.samples.length; i++) {
          walked += (route.samples[i] - route.samples[i - 1]).distance;
        }
        expect(walked, lessThanOrEqualTo(1.4 * distance), reason: reason);
        expect(route.length, closeTo(walked, 0.5), reason: reason);
        _expectFadeMatchesClearance(
          route,
          otherBodies: otherBodies,
          plates: plates,
        );
      }
    });
  });

  group('ends of the path', () {
    test('lie 3 px outside both bodies', () {
      for (final edgeDrawn in [false, true]) {
        final route = _route(
          fromRadius: 12,
          toRadius: 26,
          edgeDrawn: edgeDrawn,
        );
        expect(route.departure.distance, closeTo(15, 0.5));
        expect((route.arrival - _target).distance, closeTo(29, 0.5));
        // On the facing sides of the bodies.
        expect(route.departure.dx, greaterThan(10));
        expect(route.arrival.dx, lessThan(180));
      }
    });

    test('lie 3 px outside the halo of an online source', () {
      final halo = constellationPresenceHaloGeometry(
        body: Rect.fromCircle(center: _source, radius: _radius),
      ).outerRadius;
      expect(halo, greaterThan(_radius + 1));
      for (final edgeDrawn in [false, true]) {
        final route = _route(sourceHaloRadius: halo, edgeDrawn: edgeDrawn);
        expect(route.departure.distance, closeTo(halo + 3, 0.5));
        expect((route.arrival - _target).distance, closeTo(23, 0.5));
      }
    });

    test('lie 3 px outside the selection ring of a selected target', () {
      final targets = [
        _circle(_target),
        ConstellationActivityRoundedRect(
          rect: Rect.fromCenter(center: _target, width: 40, height: 40),
          cornerRadius: 10,
        ),
      ];
      for (final target in targets) {
        for (final edgeDrawn in [false, true]) {
          final route = _route(
            target: target,
            selectionRingRadius: 30,
            edgeDrawn: edgeDrawn,
          );
          expect((route.arrival - _target).distance, closeTo(33, 0.5));
          expect(route.departure.distance, closeTo(23, 0.5));
        }
      }
    });

    test('follow the real shape of a rounded rectangle', () {
      ConstellationActivityRoundedRect square(Offset centre) =>
          ConstellationActivityRoundedRect(
            rect: Rect.fromCenter(center: centre, width: 40, height: 40),
            cornerRadius: 10,
          );
      expect(
        _route(target: square(_target), edgeDrawn: true).arrival,
        _near(const Offset(177, 0)),
      );
      // Over the rounded corner: 10·√2 to the corner's centre, 10 to its edge.
      const corner = Offset(150, 150);
      final arrival = _route(target: square(corner), edgeDrawn: true).arrival;
      expect(
        (arrival - corner).distance,
        closeTo(10 * math.sqrt2 + 10 + 3, 0.5),
      );
      expect(arrival.dx, closeTo(arrival.dy, 0.01));
    });
  });

  test('cumulative length runs from 0 to the length of the path', () {
    final routes = {
      'default': _route(),
      'drawn edge': _route(edgeDrawn: true),
      'wide bow': _route(otherBodies: [_circle(const Offset(100, 0), 60)]),
      'long diagonal': _route(to: const Offset(500, -400)),
      'selected, online': _route(selectionRingRadius: 30, sourceHaloRadius: 28),
    };
    for (final MapEntry(key: name, value: route) in routes.entries) {
      final lengths = route.cumulativeLengths;
      expect(lengths, hasLength(route.samples.length), reason: name);
      expect(lengths.length, greaterThan(1), reason: name);
      expect(lengths.first, 0, reason: name);
      for (var i = 1; i < lengths.length; i++) {
        expect(lengths[i], greaterThan(lengths[i - 1]), reason: '$name, $i');
        expect(
          lengths[i] - lengths[i - 1],
          closeTo((route.samples[i] - route.samples[i - 1]).distance, 0.01),
          reason: '$name, $i',
        );
      }
      expect(lengths.last, closeTo(route.length, 1e-6), reason: name);
      expect(route.samples.first, _near(route.departure, 1e-6), reason: name);
      expect(route.samples.last, _near(route.arrival, 1e-6), reason: name);
    }
  });

  group('strength along the path', () {
    test('is full everywhere without other obstacles', () {
      for (final route in [
        _route(),
        _route(edgeDrawn: true),
        _route(selectionRingRadius: 30, sourceHaloRadius: 28),
      ]) {
        expect(route.strengths, hasLength(route.samples.length));
        expect(route.strengths, everyElement(closeTo(1, 0.001)));
      }
    });

    test('is zero under a plate and inside a body on a drawn edge', () {
      const plate = Rect.fromLTRB(40, -10, 70, 10);
      final body = _circle(const Offset(130, 0), 15);
      final route = _route(
        edgeDrawn: true,
        plates: const [plate],
        otherBodies: [body],
      );
      _expectFadeMatchesClearance(
        route,
        plates: const [plate],
        otherBodies: [body],
      );
      expect(route.strengths, contains(closeTo(0, 0.001)));
      expect(route.strengths, contains(closeTo(1, 0.001)));
    });

    test('is zero under a plate a free route cannot avoid', () {
      final plate = _plate(50, 4, 130, 100);
      final bodies = [_body(90, -20, 20), _body(90, -70, 25)];
      final route = _route(plates: [plate], otherBodies: bodies);
      _expectFadeMatchesClearance(route, plates: [plate], otherBodies: bodies);
      expect(route.strengths, contains(closeTo(0, 0.001)));
      expect(route.strengths, contains(closeTo(1, 0.001)));
    });

    test('is full from exactly 5 px off a body and 3 px off a plate', () {
      ConstellationActivityRoute passing({double? body, double? plate}) =>
          _route(
            edgeDrawn: true,
            otherBodies: [
              if (body != null) _circle(Offset(100, 1000 + body), 1000),
            ],
            // Along the whole path, so also next to both end bodies.
            plates: [
              if (plate != null) Rect.fromLTRB(-50, plate, 250, plate + 20),
            ],
          );
      expect(passing(body: 5).strengths, everyElement(closeTo(1, 1e-6)));
      expect(passing(plate: 3).strengths, everyElement(closeTo(1, 1e-6)));
      expect(passing(body: 4.8).strengths, contains(lessThan(0.9999)));
      expect(passing(plate: 2.8).strengths, everyElement(lessThan(0.9999)));
    });

    test('rises with the distance from a body over 5 px', () {
      // The edge passes the big body 1 px away and leaves it slowly.
      final body = _circle(const Offset(100, 101), 100);
      final route = _route(edgeDrawn: true, otherBodies: [body]);
      _expectFadeMatchesClearance(route, otherBodies: [body]);
      _expectStrengthRises(route, (p) => _bodyClearance(p, body), band: 5);
    });

    test('rises with the distance from a plate over 3 px', () {
      // The edge climbs 1 px in 20, so it leaves the plate slowly.
      const plate = Rect.fromLTRB(-100, -40, 300, 3);
      final route = _route(
        to: const Offset(200, 10),
        edgeDrawn: true,
        plates: const [plate],
      );
      _expectFadeMatchesClearance(route, plates: const [plate]);
      _expectStrengthRises(route, (p) => _plateClearance(p, plate), band: 3);
    });
  });

  group('target outline', () {
    void expectOutline(
      ConstellationActivityShape shape,
      Map<int, Offset> points,
    ) => points.forEach((degrees, point) {
      expect(
        shape.outlineAt(_rad(degrees)),
        _near(point),
        reason: 'at $degrees°',
      );
    });

    test('of a circle is exact', () {
      expectOutline(_circle(const Offset(100, 50)), const {
        0: Offset(120, 50),
        45: Offset(114.142, 64.142),
        90: Offset(100, 70),
        180: Offset(80, 50),
      });
    });

    test('of a rounded rectangle is exact on its sides and corners', () {
      expectOutline(
        const ConstellationActivityRoundedRect(
          rect: Rect.fromLTRB(60, 30, 140, 70),
          cornerRadius: 10,
        ),
        const {
          0: Offset(140, 50),
          45: Offset(120, 70),
          90: Offset(100, 70),
          180: Offset(60, 50),
        },
      );
      // 45° meets the rounded corner: 10 + 10/√2 from the centre on each axis.
      expectOutline(
        const ConstellationActivityRoundedRect(
          rect: Rect.fromLTRB(80, 30, 120, 70),
          cornerRadius: 10,
        ),
        const {
          0: Offset(120, 50),
          45: Offset(117.071, 67.071),
          90: Offset(100, 70),
          180: Offset(80, 50),
        },
      );
    });

    test('is the shape itself, or the selection ring when selected', () {
      Map<int, Offset> ring(double radius) => {
        for (final degrees in [0, 45, 90, 180])
          degrees: _target + Offset.fromDirection(_rad(degrees), radius),
      };
      expectOutline(_route().outline, ring(20));
      expectOutline(_route(selectionRingRadius: 30).outline, ring(30));

      final square = ConstellationActivityRoundedRect(
        rect: Rect.fromCenter(center: _target, width: 40, height: 40),
        cornerRadius: 10,
      );
      expectOutline(_route(target: square).outline, const {
        0: Offset(220, 0),
        45: Offset(217.071, 17.071),
        90: Offset(200, 20),
        180: Offset(180, 0),
      });
      expectOutline(
        _route(target: square, selectionRingRadius: 30).outline,
        ring(30),
      );
    });
  });

  group('lit centre of the outline', () {
    test('is where the path arrives when no plate covers it', () {
      for (final route in [
        _route(),
        _route(to: const Offset(-90, 150)),
        _route(edgeDrawn: true),
        // Covers the far side of the target only.
        _route(plates: const [Rect.fromLTRB(205, -30, 260, 30)]),
      ]) {
        final centre = route.outline.centre;
        _expectAngle(
          route.litAngle,
          (route.arrival - centre).direction * 180 / math.pi,
        );
      }
    });

    test('moves to the nearest uncovered angle and 10 degrees on', () {
      _expectAngle(
        _route(
          edgeDrawn: true,
          plates: const [Rect.fromLTRB(170, -11, 190, 3)],
        ).litAngle,
        160,
      );
      _expectAngle(
        _route(
          edgeDrawn: true,
          plates: const [Rect.fromLTRB(170, -3, 190, 11)],
        ).litAngle,
        200,
        reason: 'the mirrored plate frees the other side first',
      );
    });

    test('goes clockwise when both sides are equally far, up to 150°', () {
      // Covered up to x = 209: free from 120° on either side of the arrival.
      _expectAngle(
        _route(
          edgeDrawn: true,
          plates: const [Rect.fromLTRB(150, -40, 209, 40)],
        ).litAngle,
        180 + 120 + 10,
      );
      // Covered up to x = 217: free from exactly 150°.
      _expectAngle(
        _route(
          edgeDrawn: true,
          plates: const [Rect.fromLTRB(150, -40, 217, 40)],
        ).litAngle,
        180 + 150 + 10,
      );
    });

    test('stays at the arrival when nothing within 150° is free', () {
      for (final plate in const [
        Rect.fromLTRB(150, -40, 250, 40),
        // Only the far tip, more than 150° away, is free.
        Rect.fromLTRB(150, -40, 218.5, 40),
      ]) {
        _expectAngle(
          _route(edgeDrawn: true, plates: [plate]).litAngle,
          180,
          reason: '$plate',
        );
      }
    });

    test('is judged on the selection ring when the target is selected', () {
      const plate = Rect.fromLTRB(176, -11, 190, 3);
      _expectAngle(
        _route(edgeDrawn: true, plates: const [plate]).litAngle,
        160,
        reason: 'the body is covered',
      );
      _expectAngle(
        _route(
          edgeDrawn: true,
          plates: const [plate],
          selectionRingRadius: 30,
        ).litAngle,
        180,
        reason: 'the ring is not covered',
      );
    });
  });

  test('translating moves the route as it is, without a new choice', () {
    const offset = Offset(300, 40);
    final wall = _circle(
      offset + Offset(100, 40 * _defaultSide()),
    );
    final route = _route();
    expect(_relativeBow(route), closeTo(16, 0.5));
    final rescored = _route(
      from: _source + offset,
      to: _target + offset,
      otherBodies: [wall],
    );
    expect(
      _bow(rescored, from: _source + offset, to: _target + offset) *
          _defaultSide(),
      closeTo(-16, 0.5),
      reason: 'a route chosen at the new place takes the other side',
    );

    final faded = _route(
      edgeDrawn: true,
      plates: const [Rect.fromLTRB(170, -11, 190, 3)],
    );
    for (final route in [route, faded]) {
      final before = [...route.samples];
      final moved = route.translate(offset);
      expect(moved.samples, hasLength(before.length));
      for (var i = 0; i < before.length; i++) {
        expect(moved.samples[i], _near(before[i] + offset, 0.001));
      }
      expect(moved.departure, _near(before.first + offset, 0.001));
      expect(moved.arrival, _near(before.last + offset, 0.001));
      expect(moved.length, closeTo(route.length, 0.001));
      expect(moved.cumulativeLengths, route.cumulativeLengths);
      expect(moved.strengths, route.strengths);
      expect(moved.litAngle, closeTo(route.litAngle, 1e-9));
      expect(moved.outline.outlineAt(0), _near(const Offset(220, 0) + offset));
    }
  });

  group('no route', () {
    test('between bodies that touch, overlap or coincide', () {
      for (final edgeDrawn in [false, true]) {
        for (final to in const [
          Offset(40, 0),
          Offset(24, 18),
          Offset(5, 0),
          Offset.zero,
        ]) {
          final targets = [
            _circle(to),
            ConstellationActivityRoundedRect(
              rect: Rect.fromCenter(center: to, width: 40, height: 40),
              cornerRadius: 10,
            ),
          ];
          for (final target in targets) {
            expect(
              _routeOrNull(target: target, edgeDrawn: edgeDrawn),
              isNull,
              reason: '${target.runtimeType} at $to, drawn edge: $edgeDrawn',
            );
          }
        }
      }
    });

    test('when the gap is too small for the clearance at both ends', () {
      for (final edgeDrawn in [false, true]) {
        final reason = 'drawn edge: $edgeDrawn';
        expect(
          _routeOrNull(to: const Offset(44, 0), edgeDrawn: edgeDrawn),
          isNull,
          reason: 'bodies 4 px apart, $reason',
        );
        // 20 px between the bodies: enough until a halo or a ring takes it.
        const to = Offset(60, 0);
        expect(
          _routeOrNull(to: to, edgeDrawn: edgeDrawn),
          isNotNull,
          reason: 'bodies 20 px apart, $reason',
        );
        expect(
          _routeOrNull(to: to, sourceHaloRadius: 36, edgeDrawn: edgeDrawn),
          isNull,
          reason: 'halo 4 px from the target, $reason',
        );
        expect(
          _routeOrNull(to: to, selectionRingRadius: 36, edgeDrawn: edgeDrawn),
          isNull,
          reason: 'ring 4 px from the source, $reason',
        );
        expect(
          _routeOrNull(
            to: to,
            sourceHaloRadius: 28,
            selectionRingRadius: 28,
            edgeDrawn: edgeDrawn,
          ),
          isNull,
          reason: 'halo and ring 4 px apart, $reason',
        );
      }
    });
  });
}
