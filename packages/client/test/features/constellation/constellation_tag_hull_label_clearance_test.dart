@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_camera_controls.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/field_tag_menu.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/field_tag_hull.dart';

const _imported = 'Imported';
const _other = 'Workshop';
const _secondMembers = ['a1', 'bob', 'dan'];
const _surface = Size(1440, 900);

// Imported and Workshop have neighboring uppermost contacts. The crowded
// rows and the column below Ann leave clear pockets on the Field, but
// the pill cannot clear the node captions by sliding along one axis alone.
final _anchors = {
  for (final (id, x, y) in [
    ('ann', 0.0, -3.05),
    ('bob', 0.0, -2.75),
    ('cid', 0.0, -2.2),
    ('dan', 0.0, -1.8),
    ('eve', 0.0, 1.5),
    for (var n = 0; n < 10; n++) ('column-$n', 0.0, -1.6 + n * .30),
    for (var n = -8; n <= 8; n++)
      if (n != 0) ...[('a$n', n * .7, -3.0), ('b$n', n * .7, -2.75)],
  ])
    ConstellationAnchorTarget.person(id): arrangePosition(x, y),
};

Finder _withKeyPrefix(String prefix) => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith(prefix),
    _ => false,
  },
);

Finder get _viewer => find.byType(InteractiveViewer);

Finder _pill(String name) => find.ancestor(
  of: fieldHullLabel(name),
  matching: find.byType(TextButton),
);

Finder get _nodeMarkers => _withKeyPrefix(TestIds.graphNode(''));
Finder get _overlay => find.byType(ConstellationViewportOverlay);

// A person’s name is currently painted by the viewport overlay, not by the
// graph.node marker itself. Accept either rendering location and identify
// the actual Text by the display name from the wire, never by a plate key.
Finder _captionOf(String id) {
  final name = find.text(hullDragPersonName(id));
  final insideMarker = find.descendant(of: hullNode(id), matching: name);
  return insideMarker.evaluate().isNotEmpty
      ? insideMarker
      : find.descendant(of: _overlay, matching: name);
}

Future<void> _field(
  WidgetTester tester,
  Future<void> Function(HullDragHarness) verify, {
  bool twoHulls = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _surface;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await withHullDragField(
    tester,
    (harness) async {
      await tester.pumpAndSettle();
      final surface = MediaQuery.sizeOf(tester.element(_viewer));
      expect(surface, _surface);
      expect(
        Localizations.localeOf(tester.element(_viewer)),
        const Locale('en'),
      );
      await verify(harness);
    },
    arranging: false,
    locale: const Locale('en'),
    surface: _surface,
    useDefaultCamera: true,
    initialAnchors: _anchors,
    additionalPeople: [
      for (final target in _anchors.keys)
        if (!hullDragPeople.contains(target.id)) target.id,
    ],
    // Imported contacts need not have trust edges or trust badges.
    extraFieldData: const {'edges': <dynamic>[]},
    tagMembers: {
      'tag-a': hullDragMembers,
      if (twoHulls) 'tag-b': _secondMembers,
    },
    tagNames: const {'tag-a': _imported, 'tag-b': _other},
  );
}

Rect _topMemberCaption(
  WidgetTester tester,
  List<String> members,
  String expectedTop,
) {
  final viewport = tester.getRect(_viewer);
  final visible = {
    for (final id in members)
      if (tester.getRect(hullNode(id)) case final marker
          when viewport.contains(marker.center))
        id: marker,
  };
  expect(visible, isNotEmpty);
  final MapEntry(key: id, value: marker) = visible.entries.reduce(
    (a, b) => a.value.center.dy <= b.value.center.dy ? a : b,
  );
  // In the Field the marker and its name are siblings across two layers.
  // Check the actual wire name and the caption's attachment to that marker.
  expect(id, expectedTop, reason: 'the expected uppermost member is visible');
  final finder = _captionOf(id);
  expect(finder, findsOneWidget);
  final caption = tester.getRect(finder);
  expect(viewport.overlaps(caption), isTrue);
  expect(
    (caption.center - marker.center).distance,
    lessThan(marker.longestSide + caption.height),
    reason: 'the wire name stays beside ${TestIds.graphNode(id)}',
  );
  return caption;
}

Map<String, Rect> _captions(WidgetTester tester) {
  final viewport = tester.getRect(_viewer);
  final names = {
    'Я',
    for (final target in _anchors.keys) hullDragPersonName(target.id),
  };
  final captions = find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w is ConstellationViewportOverlay ||
          (w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                TestIds.graphNode(''),
              )),
    ),
    matching: find.byWidgetPredicate(
      (w) => w is Text && names.contains(w.data),
    ),
  );
  return {
    for (final (index, element) in captions.evaluate().indexed)
      if (tester.getRect(captions.at(index)) case final rect
          when viewport.overlaps(rect))
        'caption ${(element.widget as Text).data} ($index)': rect,
  };
}

Map<String, Rect> _markers(WidgetTester tester) {
  final viewport = tester.getRect(_viewer);
  final markers = _nodeMarkers;
  return {
    for (final (index, element) in markers.evaluate().indexed)
      if (tester.getRect(markers.at(index)) case final rect
          when viewport.overlaps(rect))
        'marker ${element.widget.key}': rect,
  };
}

Iterable<String> _overlaps(Rect pill, Map<String, Rect> obstacles) sync* {
  for (final MapEntry(key: description, value: rect) in obstacles.entries) {
    if (pill.overlaps(rect)) yield '$description ($rect) overlaps pill ($pill)';
  }
}

void main() {
  testWidgets('Imported clears the uppermost member’s rendered name', (
    tester,
  ) async {
    await _field(tester, (_) async {
      final caption = _topMemberCaption(tester, hullDragMembers, 'ann');
      final pill = tester.getRect(_pill(_imported));
      expect(_overlaps(pill, {'top member Ann’s name': caption}), isEmpty);
    });
  });

  testWidgets('Imported clears every visible caption and marker', (
    tester,
  ) async {
    await _field(tester, (_) async {
      final pill = tester.getRect(_pill(_imported));
      final captions = _captions(tester);
      final markers = _markers(tester);
      expect(captions.length, greaterThan(1));
      expect(markers.length, greaterThan(1));
      expect(_overlaps(pill, {...captions, ...markers}), isEmpty);
    });
  });

  testWidgets('Imported is fully within the camera-safe viewport', (
    tester,
  ) async {
    await _field(tester, (_) async {
      final pill = tester.getRect(_pill(_imported));
      final controls = tester.widget<ConstellationCameraControls>(
        find.byType(ConstellationCameraControls),
      );
      final insets = controls.viewportInsets;
      final safe = insets.deflateRect(tester.getRect(_viewer));
      expect(pill.left, greaterThanOrEqualTo(safe.left));
      expect(pill.top, greaterThanOrEqualTo(safe.top));
      expect(pill.right, lessThanOrEqualTo(safe.right));
      expect(pill.bottom, lessThanOrEqualTo(safe.bottom));
    });
  });

  testWidgets('tapping the centre of Imported opens its named menu', (
    tester,
  ) async {
    await _field(tester, (_) async {
      final label = _pill(_imported);
      expect(label.hitTestable(), findsOneWidget);
      await openHullMenu(tester, tester.getCenter(label), _imported);
    });
  });

  testWidgets(
    'two hull pills leave room for each other and for visible names',
    (tester) async {
      await _field(tester, (_) async {
        _topMemberCaption(tester, hullDragMembers, 'ann');
        _topMemberCaption(tester, _secondMembers, 'a1');
        final imported = tester.getRect(_pill(_imported));
        final other = tester.getRect(_pill(_other));
        final captions = _captions(tester);
        expect([
          ..._overlaps(imported, {'$_other pill': other}),
          ..._overlaps(imported, captions),
          ..._overlaps(other, captions),
        ], isEmpty);
      }, twoHulls: true);
    },
  );

  testWidgets(
    'panning at default zoom keeps Imported clear of the translated names',
    (tester) async {
      await _field(tester, (harness) async {
        final captionBefore = _topMemberCaption(tester, hullDragMembers, 'ann');
        final pillBefore = tester.getRect(_pill(_imported));
        final captionsBefore = _captions(tester);
        final camera = tester
            .widget<InteractiveViewer>(_viewer)
            .transformationController!;
        final scale = camera.value.getMaxScaleOnAxis();
        final translation = camera.value.getTranslation();
        const start = Offset(250, 300);
        final graph = harness.cubit.graphController;
        final startInScene = graph.globalToScene(start)!;
        final hull = buildConstellationTagHullPath([
          for (final id in hullDragMembers)
            graph.getPositionOrNullForId('fp:$id')!,
        ]);
        expect(tester.getRect(_viewer).contains(start), isTrue);
        expect(harness.cubit.mapNodeAtSceneCentre(startInScene), isNull);
        expect(hull.contains(startInScene), isFalse);
        expect(pillBefore.contains(start), isFalse);
        // Move the hull toward the camera's top inset and take some of the
        // surrounding row out of view. This is not just a rigid x translation.
        await tester.dragFrom(start, const Offset(-170, -28));
        await tester.pumpAndSettle();
        expect(camera.value.getMaxScaleOnAxis(), scale);
        expect(camera.value.getTranslation(), isNot(translation));
        final caption = _topMemberCaption(tester, hullDragMembers, 'ann');
        expect(caption.center, isNot(captionBefore.center));
        final liveCaptions = _captions(tester);
        expect(
          liveCaptions.length,
          lessThan(captionsBefore.length),
          reason: 'some visible captions leave the viewport',
        );
        final pill = tester.getRect(_pill(_imported));
        expect(tester.getRect(_viewer).overlaps(pill), isTrue);
        expect(
          pill,
          isNot(pillBefore),
          reason: 'the pill follows the new camera layout',
        );
        expect(_overlaps(pill, liveCaptions), isEmpty);
      });
    },
  );
}
