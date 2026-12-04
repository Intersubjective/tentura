import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/constellation_drag_cluster.dart';
import 'package:tentura/features/constellation/domain/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

const _body = kConstellationDragPersonBodySize;

ConstellationPoint _anchorPoint(double x, double y) =>
    constellationV1AnchorToPoint(
      ConstellationAnchorPosition(
        xUnits: x,
        yUnits: y,
        coordinateSpaceVersion: 1,
      ),
    );

List<ConstellationPoint> _placePeople(
  int count,
  ConstellationPoint preferred, {
  ConstellationFootprint? footprint,
}) {
  final pins = <ConstellationPoint>[];
  for (var index = 0; index < count; index++) {
    pins.add(
      constellationFindFreePin(
        preferred: preferred,
        bodySize: _body,
        footprint: footprint,
        occupiedPositions: pins,
      ),
    );
  }
  return pins;
}

void _expectRepeatablePin(
  List<ConstellationPoint> pins,
  ConstellationPoint preferred, {
  ConstellationFootprint? footprint,
}) {
  final occupied = List<ConstellationPoint>.unmodifiable(
    pins.take(pins.length - 1),
  );
  ConstellationPoint placeNext() => constellationFindFreePin(
    preferred: preferred,
    bodySize: _body,
    footprint: footprint,
    occupiedPositions: occupied,
  );
  final first = placeNext();
  final second = placeNext();
  expect(second, first, reason: 'Identical inputs must return the same pin');
  expect(first, pins.last);
}

Rect _asRect(ConstellationBounds bounds) =>
    Rect.fromLTRB(bounds.left, bounds.top, bounds.right, bounds.bottom);

void _expectClearPins(
  List<ConstellationPoint> pins, {
  ConstellationFootprint? footprint,
}) {
  final markers = <Rect>[];
  for (final (index, pin) in pins.indexed) {
    final bounds = footprint == null
        ? constellationRenderedBounds(centre: pin, size: _body)
        : constellationPlacedNodeBounds(
            centre: pin,
            size: _body,
            footprint: footprint,
          );
    expect(
      constellationPointWithinEnvelope(pin),
      isTrue,
      reason: 'Person ${index + 1} has an out-of-envelope pin at $pin',
    );
    expect(
      constellationBoundsWithinCanvas(bounds),
      isTrue,
      reason: 'Person ${index + 1} extends outside the canvas',
    );
    markers.add(_asRect(bounds));
  }
  for (final (index, marker) in markers.indexed) {
    for (var earlier = 0; earlier < index; earlier++) {
      expect(
        marker.overlaps(markers[earlier]),
        isFalse,
        reason:
            'Person ${index + 1} at ${pins[index]} overlaps '
            'person ${earlier + 1} at ${pins[earlier]}',
      );
    }
  }
  expect(pins.toSet(), hasLength(pins.length));
}

void main() {
  group('Default pin placement on a crowded Field', () {
    final centre = constellationCanvasCentrePoint();

    test(
      'keeps preferred pins and ring order as 70 people get separate markers',
      () {
        ConstellationPoint place(
          ConstellationPoint preferred,
          List<ConstellationPoint> occupied,
        ) => constellationFindFreePin(
          preferred: preferred,
          bodySize: _body,
          occupiedPositions: occupied,
        );

        final offCentre = _anchorPoint(1, 1);
        expect(place(offCentre, []), offCentre);
        final edge = _anchorPoint(40, 0);
        expect(place(_anchorPoint(41, 0), []), edge);

        // The first ten angular candidates are occupied. Their bounds also
        // block the remaining first-ring candidates, so the search continues
        // at the first angle of the second ring.
        const firstTenOnRingOne = <ConstellationPoint>[
          (x: 8232.0, y: 8192.0),
          (x: 8228.955181300451, y: 8207.307337294604),
          (x: 8220.284271247461, y: 8220.284271247461),
          (x: 8207.307337294604, y: 8228.955181300451),
          (x: 8192.0, y: 8232.0),
          (x: 8176.692662705396, y: 8228.955181300451),
          (x: 8163.715728752538, y: 8220.284271247461),
          (x: 8155.044818699548, y: 8207.307337294604),
          (x: 8152.0, y: 8192.0),
          (x: 8155.044818699548, y: 8176.692662705396),
        ];
        expect(
          place(centre, [centre, ...firstTenOnRingOne]),
          (x: 8272.0, y: 8192.0),
        );

        // The first ring starts outward from the canvas centre. With that
        // candidate occupied it continues in angle order on the same ring.
        final north = _anchorPoint(0, -1);
        final outward = (x: north.x, y: north.y - 40);
        final clockwise = (x: north.x + 40, y: north.y);
        expect(place(north, [north]), outward);
        expect(place(north, [north, outward]), clockwise);
        expect(
          place(north, [
            north,
            outward,
            clockwise,
            (x: north.x, y: north.y + 40),
            (x: north.x - 40, y: north.y),
          ]),
          (x: north.x, y: north.y - 80),
        );

        final pins = _placePeople(70, centre);
        expect(pins.first, centre);
        _expectRepeatablePin(pins, centre);
        _expectClearPins(pins);
      },
    );

    test(
      'gives the 66th person a clear marker away from the occupied centre',
      () {
        final pins = _placePeople(66, centre);
        final last = pins.last;
        expect(last, isNot(centre));
        final lastMarker = _asRect(
          constellationRenderedBounds(centre: last, size: _body),
        );
        for (final pin in pins.take(65)) {
          expect(
            lastMarker.overlaps(
              _asRect(constellationRenderedBounds(centre: pin, size: _body)),
            ),
            isFalse,
            reason: 'The 66th person at $last overlaps an earlier pin at $pin',
          );
        }
      },
    );

    test('places 70 people with room for their labels and repeatable pins', () {
      final footprint = constellationNodeFootprint(
        kind: ConstellationFootprintKind.person,
        bodySize: 40,
        hasAuthorChip: false,
        metrics: (
          labelGap: 4,
          personLabelWidth: 100,
          personLabelHeight: 20,
          requestLabelWidth: 100,
          requestLabelHeight: 20,
          chipWidth: 120,
          chipHeight: 32,
          badgeOverhang: 8,
        ),
      );
      final pins = _placePeople(70, centre, footprint: footprint);
      _expectRepeatablePin(pins, centre, footprint: footprint);
      _expectClearPins(pins, footprint: footprint);
    });

    test('keeps every marker clear up to the 200-person cap', () {
      final pins = _placePeople(200, centre);
      _expectRepeatablePin(pins, centre);
      _expectClearPins(pins);
    });

    test('keeps 70 markers clear when adding people at the envelope edge', () {
      final edge = _anchorPoint(40, 0);
      final pins = _placePeople(70, edge);
      expect(pins.first, edge);
      _expectClearPins(pins);
    });
  });
}
