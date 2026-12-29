// Live resize across the phone breakpoint must not keep a layout that was
// computed for the other viewport class (#1635). Untouched nodes return to
// their cold-load seats; hand-placed nodes keep the seats the user chose.
@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';

import '../../support/phone_surface.dart';
import 'fixtures/field_caption_screen.dart';

const _desktop = Size(1440, 900);
const _resizePath = [
  Size(1280, 800),
  kPhoneSurface,
  Size(320, 568),
  kPhoneSurface,
  Size(1280, 800),
  _desktop,
];

Map<String, dynamic> _importedUnplaced({int count = 5}) {
  final response = captionContacts(count);
  final field = response['constellationField'] as Map<String, dynamic>;
  final contacts = field['peers'] as List<Map<String, dynamic>>;
  field['phantoms'] = [
    for (final contact in contacts)
      {
        '__typename': 'v2_ConstellationPhantom',
        'id': 'PH${contact['id']}',
        'removalRequested': false,
        'displayName': contact['displayName'],
        'emoji': null,
        'hasPrivateAvatar': false,
        'ownTagIds': <String>[],
        'pinState': null,
        'inviteState': 'none',
        'inviteCreatedAt': null,
        'createdAt': DateTime.utc(2026, 12).toIso8601String(),
      },
  ];
  field['peers'] = <Object?>[];
  field['edges'] = <Object?>[];
  field['directContactIds'] = <String>[];
  return response;
}

Map<String, dynamic> _importedPlaced() {
  final response = _importedUnplaced();
  final field = response['constellationField'] as Map<String, dynamic>;
  final projection = field['anchorProjection'] as Map<String, dynamic>;
  const seats = [
    Offset(-1.7, -1.4),
    Offset(1.7, -1.4),
    Offset(-1.7, 1.4),
    Offset(1.7, 1.4),
    Offset(0, 1.4),
  ];
  projection['anchors'] = <Object?>[
    {
      '__typename': 'v2_ConstellationAnchor',
      'targetKind': 'PERSON',
      'targetId': captionViewer.id,
      'xUnits': 0.0,
      'yUnits': 0.0,
      'coordinateSpaceVersion': 1,
      'revision': '1',
      'placedAt': DateTime.utc(2026, 12).toIso8601String(),
    },
    for (final (i, point) in seats.indexed)
      {
        '__typename': 'v2_ConstellationAnchor',
        'targetKind': 'PHANTOM',
        'targetId': 'PHpeer$i',
        'xUnits': point.dx,
        'yUnits': point.dy,
        'coordinateSpaceVersion': 1,
        'revision': '1',
        'placedAt': DateTime.utc(2026, 12).toIso8601String(),
      },
  ];
  return response;
}

Future<void> _resizeTo(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
}

/// Layout seats, not compact-separation presentation overrides.
Map<String, Offset> _layoutSeats(ConstellationCubit cubit) {
  final snapshot = cubit.graphController.renderSnapshot;
  final layout = snapshot.layout?.positions ?? const {};
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (layout[id] case final point?) id: Offset(point.x, point.y),
  };
}

void _expectSameSeats(
  Map<String, Offset> before,
  Map<String, Offset> after, {
  required String reason,
}) {
  expect(after.keys, unorderedEquals(before.keys), reason: reason);
  for (final id in before.keys) {
    expect(
      (after[id]! - before[id]!).distance,
      lessThan(1),
      reason: '$reason: $id moved from ${before[id]} to ${after[id]}',
    );
  }
}

// Measure the rendered markers used by accessibility, not the underlying
// layout seats: the same seats can paint very differently after a resize.
Map<int, Offset> _importedMarkerCenters(WidgetTester tester) {
  final map = tester.getRect(find.byType(ConstellationViewportOverlay));
  return {
    for (var i = 0; i < 5; i++)
      i:
          tester.getCenter(
            find.bySemanticsIdentifier('constellation.mapNode:fh:PHpeer$i'),
          ) -
          map.topLeft,
  };
}

void _testLiveFraming(String direction, Size start, List<Size> path) {
  testWidgets('untouched Field matches fresh framing $direction', (
    tester,
  ) async {
    final cold = <Size, Map<int, Offset>>{};
    for (final size in {start, ...path}) {
      await withCaptionScreen(tester, size, _importedUnplaced(), (_) {
        final centers = _importedMarkerCenters(tester);
        final area =
            Offset.zero &
            tester.getSize(find.byType(ConstellationViewportOverlay));
        expect(centers.values.toSet(), hasLength(5));
        expect(centers.values, everyElement(predicate<Offset>(area.contains)));
        cold[size] = centers;
      }, liveResize: true);
    }

    await withCaptionScreen(tester, start, _importedUnplaced(), (_) async {
      final mismatches = <String>[];
      var previous = start;
      for (final size in path) {
        // Only change the window size; no gestures, reload or fit button.
        await _resizeTo(tester, size);
        expect(tester.takeException(), isNull);
        final actual = _importedMarkerCenters(tester);
        final expected = cold[size]!;
        final outsideFraming = <String>[];
        for (final id in expected.keys) {
          final delta = (actual[id]! - expected[id]!).distance;
          // Allow minor differences in settled layout, but not a different
          // shape, zoom, or centering for the same window and contact set.
          if (delta > 12) {
            outsideFraming.add('contact $id: ${delta.toStringAsFixed(1)} px');
          }
        }
        if (outsideFraming.isNotEmpty) {
          mismatches.add('$previous → $size: ${outsideFraming.join(', ')}');
        }
        previous = size;
      }
      expect(mismatches, isEmpty, reason: 'Marker drift from a fresh Field');
    }, liveResize: true);
  });
}

void _testMinimapChoice({
  required Size start,
  required Size acrossBreakpoint,
  required bool expanded,
}) {
  final choice = expanded ? 'expanded' : 'collapsed';
  testWidgets('explicitly $choice minimap stays $choice across live resize', (
    tester,
  ) async {
    await withCaptionScreen(
      tester,
      start,
      captionContacts(5, placed: true, spacing: 3),
      (cubit) async {
        expect(cubit.fieldCameraMinimapExpanded, !expanded);
        final toggle = find.byKey(const Key('constellation.minimap.toggle'));
        if (toggle.hitTestable().evaluate().isEmpty) {
          final graph = cubit.graphController;
          graph.zoomBy(1.2 / graph.cameraScale);
          await tester.pumpAndSettle();
        }
        expect(toggle.hitTestable(), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(cubit.fieldCameraMinimapExpanded, expanded);

        for (final size in [acrossBreakpoint, start]) {
          await _resizeTo(tester, size);
          expect(
            cubit.fieldCameraMinimapExpanded,
            expanded,
            reason: 'At $size',
          );
        }
      },
      liveResize: true,
    );
  });
}

void main() {
  _testMinimapChoice(
    start: _desktop,
    acrossBreakpoint: kPhoneSurface,
    expanded: false,
  );
  _testMinimapChoice(
    start: kPhoneSurface,
    acrossBreakpoint: _desktop,
    expanded: true,
  );

  _testLiveFraming('when shrinking and widening the window', _desktop, [
    ..._resizePath,
    kPhoneSurface,
    _desktop,
    kNarrowPhoneSurface,
    _desktop,
  ]);
  _testLiveFraming('when widening and shrinking the window', kPhoneSurface, [
    _desktop,
    kPhoneSurface,
  ]);

  testWidgets(
    'untouched imported Field returns to its cold-load seats after a live resize through the phone breakpoint',
    (tester) async {
      await withCaptionScreen(
        tester,
        _desktop,
        _importedUnplaced(),
        (cubit) async {
          final cold = _layoutSeats(cubit);
          expect(cold, isNotEmpty);
          for (final size in _resizePath) {
            await _resizeTo(tester, size);
          }
          _expectSameSeats(
            cold,
            _layoutSeats(cubit),
            reason: '1440→375→1440',
          );
        },
        liveResize: true,
      );
    },
  );

  testWidgets(
    'hand-placed imported nodes keep their seats across the same live resize',
    (tester) async {
      await withCaptionScreen(
        tester,
        _desktop,
        _importedPlaced(),
        (cubit) async {
          final placed = _layoutSeats(cubit);
          expect(placed, isNotEmpty);
          for (final size in _resizePath) {
            await _resizeTo(tester, size);
            // Compact separation may spread touch targets on a phone; the
            // saved arrangement must be back once the window is expanded.
            if (size.width >= 840) {
              _expectSameSeats(
                placed,
                _layoutSeats(cubit),
                reason: 'hand-placed after $size',
              );
            }
          }
        },
        liveResize: true,
      );
    },
  );
}
