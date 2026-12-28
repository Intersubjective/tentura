import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/constellation/domain/activity/constellation_activity_pacing.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_activity.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_geometry.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_timeline.dart';

// Field activity impulses over time. The timeline has no clock: a test moves
// time with `tick(elapsed)`, as the layer that owns the ticker does.
//
// What these tests use of it:
//   ConstellationActivityTimeline(resolve: (start) => route or null)
//     add(start), tick(elapsed), setQuiet(quiet), translate(offset),
//     removePairs(pairs), unreadPulse(beaconId, at: elapsed)
//     repaint (Listenable), nextDeadline (ValueListenable<Duration?>),
//     isAnimating
//     impulses: event, route, headDistance (px along the route), head (Offset),
//       pointStrength, flashStrength, fibreStrength
//     outlines, one per lit object: beaconId, shape, distance (px outside the
//       shape), strengthAt(angle)
// Strengths are 0 to 1, before the theme's factors.

/// Planned time of the first impulse of most tests.
const _t0 = 10.0;

/// Phases of an impulse on a 100 px route, in seconds after its start.
const _travelStart = 0.16;
const _outlineStart = 0.79;
const _landing = 0.91;
const _end = 1.66;

const _zero = 1e-6;

Duration _sec(num seconds) =>
    Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());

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

ConstellationActivityPair _pair(String person, String beacon) =>
    (personId: person, beaconId: beacon);

/// A straight route of [length] px to a radius-20 object at [target], coming
/// from the direction [from] (radians, seen from the object).
ConstellationActivityRoute _route(
  double length, {
  Offset target = Offset.zero,
  double from = math.pi,
}) {
  const radius = 20.0;
  const clearance = 3.0;
  final route = constellationActivityRoute(
    source: ConstellationActivityCircle(
      centre:
          target +
          Offset.fromDirection(from, length + 2 * (radius + clearance)),
      radius: radius,
    ),
    target: ConstellationActivityCircle(centre: target, radius: radius),
    viewport: const Rect.fromLTRB(-5000, -5000, 5000, 5000),
    edgeDrawn: true,
  )!;
  expect(route.length, closeTo(length, 0.01), reason: 'route fixture');
  return route;
}

/// A bowed route, so that a position on it is not on a straight line.
ConstellationActivityRoute _curvedRoute() => constellationActivityRoute(
  source: const ConstellationActivityCircle(centre: Offset.zero, radius: 20),
  target: const ConstellationActivityCircle(
    centre: Offset(300, 0),
    radius: 20,
  ),
  viewport: const Rect.fromLTRB(-5000, -5000, 5000, 5000),
)!;

Offset _pointAlong(ConstellationActivityRoute route, double distance) {
  final lengths = route.cumulativeLengths;
  for (var i = 1; i < lengths.length; i++) {
    if (distance > lengths[i]) continue;
    final part = (distance - lengths[i - 1]) / (lengths[i] - lengths[i - 1]);
    return Offset.lerp(route.samples[i - 1], route.samples[i], part)!;
  }
  return route.arrival;
}

/// What one impulse and its object's outline show at one moment, copied out.
/// An impulse that is not there shows nothing.
typedef _Phases = ({
  double headDistance,
  double point,
  double flash,
  double fibre,
  double outline,
  double outlineDistance,
});

/// A timeline together with everything a listener of it heard.
final class _Field {
  _Field(this._resolve) {
    timeline.repaint.addListener(() => repaints++);
    timeline.nextDeadline.addListener(
      () => heardDeadlines.add(timeline.nextDeadline.value),
    );
  }

  /// Every impulse takes the same [route].
  _Field.on(ConstellationActivityRoute route) : this((_) => route);

  final ConstellationActivityRoute? Function(ConstellationActivityStart start)
  _resolve;

  final asked = <ConstellationActivityStart>[];
  final heardDeadlines = <Duration?>[];
  int repaints = 0;

  late final timeline = ConstellationActivityTimeline(
    resolve: (start) {
      asked.add(start);
      return _resolve(start);
    },
  );

  void add(ConstellationActivityStart start) => timeline.add(start);

  void tick(num seconds) => timeline.tick(_sec(seconds));

  /// Ticks 60 times a second after [from] up to and including [to].
  void run({required num from, required num to}) {
    for (var frame = 1; from + frame / 60 < to; frame++) {
      tick(from + frame / 60);
    }
    tick(to);
  }

  /// The deadline, after checking that its listeners were told about it last.
  Duration? get deadline {
    final value = timeline.nextDeadline.value;
    if (heardDeadlines.isNotEmpty) {
      expect(heardDeadlines.last, value, reason: 'a silent deadline change');
    }
    return value;
  }

  /// Pairs of the active impulses, for example `P1>B1`.
  Set<String> get active => {
    for (final impulse in timeline.impulses)
      '${impulse.event.personId}>${impulse.event.beaconId}',
  };

  /// Objects whose outline shows anywhere.
  List<String> get litObjects => [
    for (final outline in timeline.outlines)
      if (_angles.any((angle) => outline.strengthAt(angle) > _zero))
        outline.beaconId,
  ];

  ConstellationActivityRoute routeOf([
    String person = 'P1',
    String beacon = 'B1',
  ]) => timeline.impulses
      .singleWhere(
        (i) => i.event.personId == person && i.event.beaconId == beacon,
      )
      .route;

  Offset headOf([String person = 'P1', String beacon = 'B1']) => timeline
      .impulses
      .singleWhere(
        (i) => i.event.personId == person && i.event.beaconId == beacon,
      )
      .head;

  double outlineAt(double angle, [String beacon = 'B1']) {
    final outlines = timeline.outlines.where((o) => o.beaconId == beacon);
    expect(
      outlines.length,
      lessThanOrEqualTo(1),
      reason: 'outlines of $beacon',
    );
    return outlines.isEmpty ? 0 : outlines.single.strengthAt(angle);
  }

  Offset outlineCentre([String beacon = 'B1']) =>
      timeline.outlines.singleWhere((o) => o.beaconId == beacon).shape.centre;

  _Phases phases([String person = 'P1', String beacon = 'B1']) {
    final impulse = timeline.impulses
        .where((i) => i.event.personId == person && i.event.beaconId == beacon)
        .singleOrNull;
    final outline = timeline.outlines
        .where((o) => o.beaconId == beacon)
        .singleOrNull;
    return (
      headDistance: impulse?.headDistance ?? 0,
      point: impulse?.pointStrength ?? 0,
      flash: impulse?.flashStrength ?? 0,
      fibre: impulse?.fibreStrength ?? 0,
      outline: impulse == null
          ? 0
          : outline?.strengthAt(impulse.route.litAngle) ?? 0,
      outlineDistance: outline?.distance ?? 0,
    );
  }
}

final _angles = [for (var i = 0; i < 72; i++) -math.pi + i * math.pi / 36];

Matcher get _isZero => closeTo(0, _zero);
Matcher get _isFull => closeTo(1, 1e-6);
Matcher get _isVisible => greaterThan(_zero);

void _expectSamePhases(_Phases actual, _Phases expected) {
  expect(actual.headDistance, closeTo(expected.headDistance, 1e-6));
  expect(actual.point, closeTo(expected.point, 1e-6), reason: 'point');
  expect(actual.flash, closeTo(expected.flash, 1e-6), reason: 'flash');
  expect(actual.fibre, closeTo(expected.fibre, 1e-6), reason: 'fibre');
  expect(actual.outline, closeTo(expected.outline, 1e-6), reason: 'outline');
  expect(actual.outlineDistance, closeTo(expected.outlineDistance, 1e-6));
}

void _expectDark(_Phases phases, {String reason = ''}) {
  expect(phases.point, _isZero, reason: 'point $reason');
  expect(phases.flash, _isZero, reason: 'flash $reason');
  expect(phases.fibre, _isZero, reason: 'fibre $reason');
  expect(phases.outline, _isZero, reason: 'outline $reason');
}

void _expectMoved(Offset actual, Offset before, Offset by) =>
    expect((actual - before - by).distance, lessThan(1e-6));

void main() {
  /// One impulse on a 100 px route, seen [after] seconds after its start.
  _Field single(num after) => _Field.on(_route(100))
    ..add(_start(_t0))
    ..tick(_t0)
    ..tick(_t0 + after);

  group('next deadline', () {
    test('follows added and removed starts without a repaint', () {
      final field = _Field.on(_route(100));
      expect(field.deadline, isNull);

      field.add(_start(20));
      expect(field.heardDeadlines, isNotEmpty);
      expect(field.deadline, _sec(20));

      field.add(_start(15, person: 'P2'));
      expect(field.deadline, _sec(15));

      field.add(_start(30, person: 'P3'));
      expect(field.deadline, _sec(15), reason: 'a later start is not next');

      field.timeline.removePairs({_pair('P2', 'B1')});
      expect(field.deadline, _sec(20));

      field.timeline.removePairs({_pair('P1', 'B1'), _pair('P3', 'B1')});
      expect(field.deadline, isNull);

      expect(field.repaints, 0);
      expect(field.timeline.isAnimating, isFalse);
    });

    test('moves on to the next start as soon as an impulse begins', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 0.5, person: 'P2'))
        ..tick(_t0);
      expect(field.deadline, _sec(_t0 + 0.5));
      expect(field.timeline.isAnimating, isTrue);

      field.tick(_t0 + 0.5);
      expect(field.deadline, isNull);
      expect(field.timeline.isAnimating, isTrue);
      expect(field.active, {'P1>B1', 'P2>B1'});
    });
  });

  group('travel', () {
    for (final (:length, :travel) in [
      (length: 100.0, travel: 0.75),
      (length: 260.0, travel: 1.05),
      (length: 2000.0, travel: 1.10),
    ]) {
      test('over ${length.round()} px takes $travel s, and the impulse is gone '
          '0.75 s after landing', () {
        final landing = _travelStart + travel;
        final end = landing + 0.75;
        final field = _Field.on(_route(length))
          ..add(_start(_t0))
          ..tick(_t0);
        expect(field.phases().headDistance, _isZero);

        field.tick(_t0 + landing - 0.01);
        expect(field.phases().headDistance, lessThan(length - 0.1));
        field.tick(_t0 + landing);
        expect(field.phases().headDistance, closeTo(length, 0.02));
        expect(field.phases().point, _isFull);
        expect(field.phases().outline, _isVisible);

        field.tick(_t0 + end - 0.01);
        expect(field.active, {'P1>B1'});
        expect(field.phases().fibre, _isVisible);
        expect(field.phases().point, _isZero);
        field.tick(_t0 + end + 0.001);
        expect(field.active, isEmpty);
        expect(field.timeline.isAnimating, isFalse);
      });
    }

    test('starts after 0.16 s and eases in and out along the route', () {
      const length = 260.0;
      const travel = 1.05;
      const tolerance = 0.002 * length;
      final field = _Field.on(_route(length))
        ..add(_start(_t0))
        ..tick(_t0);
      for (final (after, share) in [
        (0.10, 0.0),
        (_travelStart, 0.0),
        (_travelStart + 0.25 * travel, 0.203),
        (_travelStart + 0.50 * travel, 0.5),
        (_travelStart + 0.75 * travel, 0.797),
        (_travelStart + travel, 1.0),
        (_travelStart + travel + 0.1, 1.0),
      ]) {
        field.tick(_t0 + after);
        expect(
          field.phases().headDistance,
          closeTo(share * length, share == 0 ? _zero : tolerance),
          reason: '$after s after the start',
        );
      }
    });

    test('keeps the head on a curved route at the distance travelled', () {
      final route = _curvedRoute();
      final field = _Field.on(route)
        ..add(_start(_t0))
        ..tick(_t0);
      expect((field.headOf() - route.departure).distance, _isZero);
      for (final after in [0.3, 0.5, 0.71, 0.9, 1.1]) {
        field.tick(_t0 + after);
        final expected = _pointAlong(route, field.phases().headDistance);
        expect(
          (field.headOf() - expected).distance,
          lessThan(0.05),
          reason: '$after s after the start',
        );
      }
      field.tick(_t0 + 1.5);
      expect((field.headOf() - route.arrival).distance, lessThan(0.05));
    });
  });

  group('phases on a 100 px route', () {
    test('the sender flash shows early and is gone after 0.46 s', () {
      expect(single(0.2).phases().flash, _isVisible);
      expect(single(0.46).phases().flash, _isZero);
      expect(single(0.6).phases().flash, _isZero);
    });

    test('the point appears within 0.14 s of travel and is absorbed within '
        '0.2 s of landing', () {
      expect(single(0.1).phases().point, _isZero);
      expect(single(_travelStart).phases().point, _isZero);
      expect(
        single(0.23).phases().point,
        allOf(greaterThan(0), lessThan(1)),
        reason: 'half-way in',
      );
      expect(single(0.30).phases().point, _isFull);
      expect(single(0.6).phases().point, _isFull);
      expect(single(_landing).phases().point, _isFull);
      expect(
        single(1.01).phases().point,
        allOf(greaterThan(0), lessThan(1)),
        reason: 'half-way out',
      );
      expect(single(1.11).phases().point, _isZero);
      expect(single(1.3).phases().point, _isZero);
    });

    test('the outline shows for 0.85 s from 0.12 s before landing', () {
      for (final after in [0.3, 0.7, _outlineStart]) {
        expect(single(after).phases().outline, _isZero, reason: '$after s');
      }
      for (final after in [0.85, _landing, 1.2, 1.55]) {
        expect(single(after).phases().outline, _isVisible, reason: '$after s');
      }
      expect(single(1.64).phases().outline, _isZero);
      expect(single(1.65).phases().outline, _isZero);
    });

    test('the outline moves outward from 2.5 px to at most 6 px', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..tick(_t0)
        ..tick(_t0 + _outlineStart + 0.005);
      final first = field.phases().outlineDistance;
      expect(first, closeTo(2.5, 0.1));
      expect(first, greaterThanOrEqualTo(2.5));

      var previous = first;
      for (var after = 0.80; after < 1.635; after += 0.01) {
        field.tick(_t0 + after);
        final distance = field.phases().outlineDistance;
        expect(distance, greaterThanOrEqualTo(previous), reason: '$after s');
        expect(distance, lessThanOrEqualTo(6), reason: '$after s');
        previous = distance;
      }
      expect(previous, greaterThan(first));
    });

    test('the fibre stays until 0.75 s after landing', () {
      expect(single(0.5).phases().fibre, _isVisible);
      expect(single(_landing).phases().fibre, _isVisible);
      expect(single(1.61).phases().fibre, _isVisible);
      expect(single(_end).phases().fibre, _isZero);
    });

    test('all strengths stay between 0 and 1', () {
      final field = _Field.on(_route(100))..add(_start(_t0));
      var lit = false;
      for (var frame = 0; frame <= 100; frame++) {
        field.tick(_t0 + frame / 60);
        final phases = field.phases();
        lit |= phases.outline > _zero;
        for (final strength in [
          phases.point,
          phases.flash,
          phases.fibre,
          for (final angle in _angles) field.outlineAt(angle),
        ]) {
          expect(strength, inInclusiveRange(0, 1), reason: 'frame $frame');
        }
      }
      expect(lit, isTrue);
    });
  });

  group('repaint', () {
    test('comes once per tick of an impulse and once more when it is over', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..tick(_t0 - 1);
      expect(field.repaints, 0, reason: 'nothing to show yet');

      var ticks = 0;
      for (final after in [0.0, 0.1, 0.5, _landing, 1.2, _end - 0.01]) {
        field.tick(_t0 + after);
        ticks++;
        expect(field.repaints, ticks, reason: '$after s after the start');
        expect(field.timeline.isAnimating, isTrue);
      }

      field.tick(_t0 + _end + 0.01);
      expect(field.repaints, ticks + 1, reason: 'the final repaint');
      expect(field.timeline.impulses, isEmpty);
      expect(field.litObjects, isEmpty);
      expect(field.timeline.isAnimating, isFalse);

      for (final after in [1.7, 1.75, 5, 60]) {
        field.tick(_t0 + after);
      }
      expect(field.repaints, ticks + 1, reason: 'idle ticks');
      expect(field.timeline.isAnimating, isFalse);
    });

    test(
      'comes once per tick for several impulses, until the last is over',
      () {
        final field = _Field.on(_route(100))
          ..add(_start(_t0))
          ..add(_start(_t0 + 1, person: 'P2', beacon: 'B2'))
          ..tick(_t0)
          ..tick(_t0 + 1.2);
        expect(field.repaints, 2);

        field.tick(_t0 + _end + 0.01);
        expect(field.repaints, 3);
        expect(field.active, {'P2>B2'});
        expect(field.timeline.isAnimating, isTrue);

        field.tick(_t0 + 1 + _end + 0.01);
        expect(field.repaints, 4);
        expect(field.timeline.isAnimating, isFalse);
      },
    );
  });

  group('resolver', () {
    test('is asked once, when the start is due', () {
      final start = _start(_t0);
      final field = _Field.on(_route(100))..add(start);
      expect(field.asked, isEmpty, reason: 'on add');
      field.tick(_t0 - 0.01);
      expect(field.asked, isEmpty, reason: 'before it is due');

      field.tick(_t0 + 0.01);
      expect(field.asked, [start]);
      field.run(from: _t0 + 0.01, to: _t0 + 3);
      expect(field.asked, hasLength(1));
    });

    test('decides by its answer at that moment', () {
      final route = _route(100);
      var allowed = true;
      final field = _Field((_) => allowed ? route : null)
        ..add(_start(_t0))
        ..add(_start(_t0 + 5, person: 'P2'));
      allowed = false;
      field.tick(_t0);
      expect(field.timeline.impulses, isEmpty);
      expect(field.repaints, 0);

      allowed = true;
      field.tick(_t0 + 0.1);
      expect(field.timeline.impulses, isEmpty, reason: 'not asked again');
      expect(field.asked, hasLength(1));

      field.tick(_t0 + 5);
      expect(field.active, {'P2>B1'});
    });

    test('rejecting two starts causes no repaint and leaves the next one '
        'as the deadline', () {
      final route = _route(100);
      final field =
          _Field((start) => start.event.beaconId == 'B1' ? null : route)
            ..add(_start(_t0))
            ..add(_start(_t0 + 0.2, person: 'P2'))
            ..add(_start(_t0 + 7, person: 'P3', beacon: 'B2'))
            ..tick(_t0 + 0.2);
      expect(field.asked, hasLength(2));
      expect(field.repaints, 0);
      expect(field.timeline.isAnimating, isFalse);
      expect(field.deadline, _sec(_t0 + 7));

      field.tick(_t0 + 7);
      expect(field.active, {'P3>B2'});
    });
  });

  group('late start', () {
    test('more than 1.5 s late is skipped', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 9, person: 'P2'))
        ..tick(_t0 + 1.501);
      expect(field.timeline.impulses, isEmpty);
      expect(field.timeline.isAnimating, isFalse);
      expect(field.repaints, 0);
      expect(field.deadline, _sec(_t0 + 9));
    });

    test('exactly 1.5 s late still plays', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..tick(_t0 + 1.5);
      expect(field.active, {'P1>B1'});
      expect(field.phases().headDistance, closeTo(100, 0.02));
      expect(field.phases().fibre, _isVisible);
    });

    test('joins where it would be had it begun on time', () {
      for (final late in [0.3, 1.0]) {
        final onTime = single(late);
        final found = _Field.on(_route(100))
          ..add(_start(_t0))
          ..tick(_t0 + late);
        expect(onTime.phases().point, _isVisible);
        _expectSamePhases(found.phases(), onTime.phases());

        onTime.tick(_t0 + late + 0.1);
        found.tick(_t0 + late + 0.1);
        _expectSamePhases(found.phases(), onTime.phases());
      }
    });
  });

  group('quiet', () {
    /// At [_t0] + 1 the impulse of P1 has lit its object and the one of P2 is
    /// still at its sender flash.
    _Field twoImpulses() => _Field.on(_route(100))
      ..add(_start(_t0))
      ..add(_start(_t0 + 0.75, person: 'P2', beacon: 'B2'))
      ..tick(_t0)
      ..tick(_t0 + 0.75)
      ..tick(_t0 + 1);

    test('fades everything out within 0.18 s', () {
      final field = twoImpulses();
      expect(field.phases().outline, _isVisible);
      expect(field.phases().fibre, _isVisible);
      expect(field.phases('P2', 'B2').flash, _isVisible);

      field.timeline.setQuiet(true);
      field.tick(_t0 + 1.18);
      _expectDark(field.phases(), reason: 'of P1');
      _expectDark(field.phases('P2', 'B2'), reason: 'of P2');
      expect(field.litObjects, isEmpty);

      field.tick(_t0 + 1.2);
      expect(field.timeline.isAnimating, isFalse);
      final repaints = field.repaints;
      field
        ..tick(_t0 + 1.3)
        ..tick(_t0 + 2);
      expect(field.repaints, repaints);
    });

    for (final (:moment, :endsBetween) in [
      (moment: 'while it holds', endsBetween: false),
      (moment: 'after going off during the fade', endsBetween: true),
    ]) {
      test('set again $moment does not restart the fade', () {
        final field = twoImpulses();
        expect(field.phases().fibre, _isVisible);
        expect(field.phases('P2', 'B2').point, _isVisible);
        field.timeline.setQuiet(true);
        field.tick(_t0 + 1.09);
        if (endsBetween) field.timeline.setQuiet(false);
        field.timeline.setQuiet(true);
        field.tick(_t0 + 1.18);
        _expectDark(field.phases());
        _expectDark(field.phases('P2', 'B2'));
      });
    }

    test('drops the starts due meanwhile for good and plays later ones', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 1, person: 'P2'))
        ..add(_start(_t0 + 2, person: 'P3'))
        ..tick(_t0 - 1);
      field.timeline.setQuiet(true);
      field
        ..tick(_t0)
        ..tick(_t0 + 1);
      expect(field.timeline.impulses, isEmpty);

      field.timeline.setQuiet(false);
      expect(field.deadline, _sec(_t0 + 2));
      field.tick(_t0 + 1.1);
      expect(field.timeline.impulses, isEmpty, reason: 'never caught up');
      expect(field.timeline.isAnimating, isFalse);
      expect(field.repaints, 0);

      field.tick(_t0 + 2);
      expect(field.active, {'P3>B1'});
      field.tick(_t0 + 2.5);
      expect(field.phases('P3').point, _isFull);
    });

    test('lets the fading impulse move with the map', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..tick(_t0)
        ..tick(_t0 + 0.5);
      field.timeline.setQuiet(true);
      field.tick(_t0 + 0.55);
      expect(
        field.phases().point,
        allOf(greaterThan(0), lessThan(1)),
        reason: 'it fades rather than vanishes',
      );
      final samples = field.routeOf().samples;
      expect(samples, _route(100).samples, reason: 'it keeps its route');
      final head = field.headOf();

      field.timeline.translate(const Offset(40, 0));
      _expectMoved(field.headOf(), head, const Offset(40, 0));
      _expectMoved(
        field.routeOf().arrival,
        samples.last,
        const Offset(40, 0),
      );
    });

    test('ended during the fade does not bring the impulse back', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 0.62, person: 'P2', beacon: 'B2'))
        ..tick(_t0)
        ..tick(_t0 + 0.5);
      field.timeline.setQuiet(true);
      field.tick(_t0 + 0.6);
      final fading = field.phases();
      field.timeline.setQuiet(false);

      field.tick(_t0 + 0.64);
      expect(field.phases().point, lessThanOrEqualTo(fading.point));
      expect(field.phases().fibre, lessThanOrEqualTo(fading.fibre));
      for (final after in [0.68, 0.7, _landing, 1.2]) {
        field.tick(_t0 + after);
        _expectDark(field.phases(), reason: '$after s after the start');
      }
      expect(field.active, {'P2>B2'}, reason: 'due after quiet');
      expect(field.phases('P2', 'B2').point, _isFull);
    });
  });

  group('unread pulse', () {
    /// Two impulses at once, to B1 and to B2.
    _Field twoObjects() => _Field.on(_route(100))
      ..add(_start(_t0))
      ..add(_start(_t0, person: 'P2', beacon: 'B2'));

    void pulse(_Field field, double after) =>
        field.timeline.unreadPulse('B1', at: _sec(_t0 + after));

    /// Compares every frame [from] to the end with a run without the pulse.
    void expectOnlyTheOutlineOfItsObjectDiffers(_Field pulsed, _Field plain) {
      final (a, b) = (pulsed.phases(), plain.phases());
      expect(a.headDistance, closeTo(b.headDistance, 1e-6));
      expect(a.point, closeTo(b.point, 1e-6));
      expect(a.flash, closeTo(b.flash, 1e-6));
      expect(a.fibre, closeTo(b.fibre, 1e-6));
      _expectSamePhases(pulsed.phases('P2', 'B2'), plain.phases('P2', 'B2'));
    }

    for (final (:moment, :at) in [
      (moment: 'just before the impulse starts', at: -0.1),
      (moment: 'while the impulse travels', at: 0.5),
    ]) {
      test(
        '$moment keeps the outline of its object dark, and nothing else',
        () {
          final pulsed = twoObjects();
          final plain = twoObjects();
          if (at < 0) pulsed.tick(_t0 + at);
          var sent = false;
          var litElsewhere = false;
          for (var frame = 0; frame <= 98; frame++) {
            final after = frame / 60;
            if (!sent && after >= at) {
              pulse(pulsed, at);
              sent = true;
            }
            pulsed.tick(_t0 + after);
            plain.tick(_t0 + after);
            for (final angle in _angles) {
              expect(pulsed.outlineAt(angle), _isZero, reason: '$after s');
            }
            expectOnlyTheOutlineOfItsObjectDiffers(pulsed, plain);
            litElsewhere |= pulsed.phases('P2', 'B2').outline > _zero;
          }
          expect(litElsewhere, isTrue);
        },
      );
    }

    test('during the outline puts it out within 0.18 s, and nothing else', () {
      final pulsed = twoObjects()
        ..tick(_t0)
        ..tick(_t0 + 1);
      final plain = twoObjects()
        ..tick(_t0)
        ..tick(_t0 + 1);
      expect(pulsed.phases().outline, _isVisible);
      pulse(pulsed, 1);

      for (final after in [1.05, 1.1, 1.18, 1.3, 1.6]) {
        pulsed.tick(_t0 + after);
        plain.tick(_t0 + after);
        expectOnlyTheOutlineOfItsObjectDiffers(pulsed, plain);
        if (after < 1.18) continue;
        expect(plain.phases().outline, _isVisible, reason: '$after s');
        for (final angle in _angles) {
          expect(pulsed.outlineAt(angle), _isZero, reason: '$after s');
        }
      }
    });
  });

  group('outline', () {
    test('is strongest at its contact and dark on the far side', () {
      // The contact is at the angle pi, where angles wrap around.
      final field = single(_landing + 0.1);
      final contact = field.outlineAt(field.routeOf().litAngle);
      expect(contact, _isVisible);
      for (final angle in _angles) {
        expect(field.outlineAt(angle), lessThanOrEqualTo(contact + _zero));
        expect(
          field.outlineAt(angle + 2 * math.pi),
          closeTo(field.outlineAt(angle), 1e-6),
          reason: 'a full turn from $angle',
        );
      }
      expect(field.outlineAt(math.pi - 0.1), _isVisible);
      expect(field.outlineAt(-math.pi + 0.1), _isVisible);
      expect(field.outlineAt(0), _isZero);
    });

    test('of three arrivals at one object is one, with the maximum at each '
        'angle', () {
      final routes = {
        'P1': _route(100, from: 0),
        'P2': _route(100, from: math.pi / 4),
        'P3': _route(100),
      };
      final starts = [
        _start(_t0),
        _start(_t0 + 0.2, person: 'P2'),
        _start(_t0 + 0.45, person: 'P3'),
      ];
      _Field play(Iterable<ConstellationActivityStart> some) {
        final field = _Field((start) => routes[start.event.personId]);
        some.forEach(field.add);
        return field
          ..tick(_t0)
          ..tick(_t0 + 0.2)
          ..tick(_t0 + 0.45);
      }

      final together = play(starts);
      final alone = [
        for (final start in starts) play([start]),
      ];
      // Outlines last until 1.64, 1.84 and 2.09 s: all three show at 1.4 and
      // 1.55 s, the last two at 1.7 s.
      for (final after in [1.4, 1.55, 1.7]) {
        together.tick(_t0 + after);
        for (final field in alone) {
          field.tick(_t0 + after);
        }
        expect(together.litObjects, ['B1']);
        expect(together.timeline.outlines, hasLength(1));
        for (final angle in _angles) {
          expect(
            together.outlineAt(angle),
            closeTo(
              alone.map((f) => f.outlineAt(angle)).reduce(math.max),
              1e-6,
            ),
            reason: '$after s, angle $angle',
          );
        }
      }
      expect(alone.last.phases('P3').outline, _isVisible);
    });

    test('is separate for each of two objects', () {
      final field =
          _Field(
              (start) => start.event.beaconId == 'B1'
                  ? _route(100)
                  : _route(100, target: const Offset(0, 300)),
            )
            ..add(_start(_t0))
            ..add(_start(_t0, beacon: 'B2'))
            ..tick(_t0)
            ..tick(_t0 + _landing);
      expect(field.litObjects, unorderedEquals(['B1', 'B2']));
      _expectMoved(field.outlineCentre(), Offset.zero, Offset.zero);
      _expectMoved(
        field.outlineCentre('B2'),
        Offset.zero,
        const Offset(0, 300),
      );
    });
  });

  group('removing pairs', () {
    test('takes planned and active impulses away at once with one repaint', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 3))
        ..tick(_t0)
        ..tick(_t0 + 1);
      expect(field.litObjects, ['B1']);
      final repaints = field.repaints;

      field.timeline.removePairs({_pair('P1', 'B1')});
      expect(field.timeline.impulses, isEmpty);
      expect(field.litObjects, isEmpty);
      expect(field.deadline, isNull);
      expect(field.timeline.isAnimating, isFalse);
      expect(field.repaints, repaints + 1);

      field
        ..tick(_t0 + 1.1)
        ..tick(_t0 + 3)
        ..tick(_t0 + 3.5);
      expect(field.timeline.impulses, isEmpty);
      expect(field.repaints, repaints + 1);
    });

    test('that are only planned moves the deadline without a repaint', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 1, beacon: 'B2'))
        ..add(_start(_t0 + 2, person: 'P2'));
      field.timeline.removePairs({_pair('P1', 'B1')});
      expect(field.deadline, _sec(_t0 + 1));
      expect(field.repaints, 0);

      field.tick(_t0);
      expect(field.active, isEmpty);
      field.tick(_t0 + 1);
      expect(field.active, {'P1>B2'});
      field.tick(_t0 + 2);
      expect(field.active, {'P1>B2', 'P2>B1'});
    });

    test('keeps active impulses that share only the person or the object', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0, beacon: 'B2'))
        ..add(_start(_t0, person: 'P2'))
        ..tick(_t0)
        ..tick(_t0 + 1);
      expect(field.phases('P2').outline, _isVisible);
      final others = (field.phases('P1', 'B2'), field.phases('P2'));

      field.timeline.removePairs({_pair('P1', 'B1')});
      expect(field.active, {'P1>B2', 'P2>B1'});
      expect(field.timeline.isAnimating, isTrue);
      _expectSamePhases(field.phases('P1', 'B2'), others.$1);
      _expectSamePhases(field.phases('P2'), others.$2);
    });

    test('that have no impulse changes nothing', () {
      final field = _Field.on(_route(100))
        ..add(_start(_t0))
        ..add(_start(_t0 + 3, person: 'P2'))
        ..tick(_t0);
      field.timeline.removePairs({_pair('P2', 'B2')});
      expect(field.repaints, 1, reason: 'nothing visible changed');
      expect(field.active, {'P1>B1'});
      expect(field.deadline, _sec(_t0 + 3));
    });
  });

  group('translation', () {
    const by = Offset(40, -25);

    test('moves an active route and its outline in the same phase, with one '
        'repaint', () {
      final field = single(1);
      final still = single(1);
      final before = field.phases();
      final samples = field.routeOf().samples;
      final head = field.headOf();
      final centre = field.outlineCentre();
      expect(before.outline, _isVisible);
      final repaints = field.repaints;

      field.timeline.translate(by);
      expect(field.repaints, repaints + 1);
      _expectSamePhases(field.phases(), before);

      // It stays there in later frames, in step with an impulse left alone.
      for (final after in [1.0, 1.1]) {
        if (after > 1) {
          field.tick(_t0 + after);
          still.tick(_t0 + after);
        }
        final moved = field.routeOf().samples;
        expect(moved, hasLength(samples.length));
        for (var i = 0; i < samples.length; i++) {
          _expectMoved(moved[i], samples[i], by);
        }
        _expectMoved(field.headOf(), head, by);
        _expectMoved(field.outlineCentre(), centre, by);
        _expectSamePhases(field.phases(), still.phases());
      }
    });

    test('with only planned starts changes nothing', () {
      final route = _route(100);
      final field = _Field.on(route)..add(_start(_t0));
      field.timeline.translate(by);
      expect(field.repaints, 0);
      expect(field.deadline, _sec(_t0));

      field.tick(_t0);
      expect(
        field.routeOf().samples,
        route.samples,
        reason: 'the resolver already answers for the moved map',
      );
    });
  });
}
