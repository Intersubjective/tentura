import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/ui/widget/beacon_gallery_viewer.dart';

import '../../support/phone_surface.dart';
import '../support/photo_fixture.dart';
import '../support/surface_widget_harness.dart';

const _fixtureKey = Key('photo collage');
Finder get _frame => find.byKey(_fixtureKey);
Finder get _photos => find.descendant(of: _frame, matching: find.byType(Image));

Future<void> _pumpCollage(
  WidgetTester tester,
  int count, {
  Locale locale = const Locale('en'),
}) {
  final request = Beacon.empty.copyWith(
    id: 'Bphoto-list',
    images: [
      for (var index = 0; index < count; index++)
        ImageEntity(id: 'photo-$index', width: 400, height: 300),
    ],
  );
  final providers = <ImageProvider>[
    for (final _ in request.displayImages) testPhotoProvider(),
  ];
  return pumpSurfaceWidget(
    tester,
    TenturaTheme.light(),
    SizedBox(
      key: _fixtureKey,
      width: 320,
      child: Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: locale,
          child: TenturaPhotoCollage(
            images: providers,
            onOpenGallery: (index) => unawaited(
              BeaconGalleryViewer.show(
                context,
                beacon: request,
                initialIndex: index,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Iterable<double> _gutters(List<Rect> tiles) sync* {
  for (final (index, tile) in tiles.indexed) {
    for (final other in tiles.skip(index + 1)) {
      final projection = tile.intersect(other);
      expect(tile.overlaps(other), isFalse);
      final horizontal = projection.height > 0;
      if (!horizontal && projection.width <= 0) continue;
      final gap = horizontal
          ? Rect.fromLTRB(
              math.min(tile.right, other.right),
              projection.top,
              math.max(tile.left, other.left),
              projection.bottom,
            )
          : Rect.fromLTRB(
              projection.left,
              math.min(tile.bottom, other.bottom),
              projection.right,
              math.max(tile.top, other.top),
            );
      // A third tile spanning the gap makes these thumbnails nonadjacent.
      if (!tiles.any(gap.overlaps)) yield horizontal ? gap.width : gap.height;
    }
  }
}

List<Offset> _corners(Rect rect) => [
  rect.topLeft,
  rect.topRight,
  rect.bottomLeft,
  rect.bottomRight,
];

void _expectRoundCorners(WidgetTester tester, Finder tile) {
  final frameCorners = _corners(tester.getRect(_frame));
  final clips = find.descendant(of: _frame, matching: find.byType(ClipRRect));
  final ancestors = find.ancestor(of: tile, matching: clips);
  final clipRects = [
    for (var index = 0; index < ancestors.evaluate().length; index++)
      (
        points: _corners(tester.getRect(ancestors.at(index))),
        clip: tester.widget<ClipRRect>(ancestors.at(index)),
      ),
  ];
  for (final (index, point) in _corners(tester.getRect(tile)).indexed) {
    final appliedRadii = [
      for (final (:points, :clip) in clipRects)
        if (clip.clipBehavior != Clip.none &&
            (points[index] - point).distance < 0.001)
          switch (index) {
            0 => clip.borderRadius.resolve(TextDirection.ltr).topLeft,
            1 => clip.borderRadius.resolve(TextDirection.ltr).topRight,
            2 => clip.borderRadius.resolve(TextDirection.ltr).bottomLeft,
            _ => clip.borderRadius.resolve(TextDirection.ltr).bottomRight,
          },
    ];
    final isOuter = (frameCorners[index] - point).distance < 0.001;
    final radius = isOuter ? TenturaRadii.thumbnail : TenturaRadii.photoInner;
    expect(
      appliedRadii,
      contains(Radius.circular(radius)),
      reason: 'Clip at $point',
    );
    expect(
      appliedRadii.map((radius) => radius.x),
      everyElement(lessThanOrEqualTo(radius)),
    );
  }
}

void main() {
  for (final (locale, label) in [
    (const Locale('en'), '2 more photos'),
    (const Locale('ru'), 'Ещё 2 фото'),
  ]) {
    testWidgets(
      '375×667 ${locale.languageCode}: overflow announces 2 photos and opens the first hidden photo',
      (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          await _pumpCollage(tester, 5, locale: locale);
          expect(tester.getSize(find.byType(Scaffold)), kPhoneSurface);
          final more = find.text('+2');
          expect(more, findsOneWidget);
          final moreCenter = tester.getCenter(more);
          final previews = [
            for (var index = 0; index < _photos.evaluate().length; index++)
              if (!tester.getRect(_photos.at(index)).contains(moreCenter))
                _photos.at(index),
          ];
          expect(previews, hasLength(3));
          final announcement = find.bySemanticsLabel(label);
          expect(announcement, findsOneWidget);
          expect(tester.getSemantics(announcement).label, label);

          await tester.tap(announcement);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final gallery = tester.widget<BeaconGalleryViewer>(
            find.byType(BeaconGalleryViewer),
          );
          expect(gallery.initialIndex, 3);
          expect(find.text('4 / 5'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets('up to three photos are all visible without an overflow tile', (
    tester,
  ) async {
    final visible = <int>[];
    for (final count in [1, 2, 3]) {
      await _pumpCollage(tester, count);
      visible.add(_photos.evaluate().length);
      expect(find.textContaining('+'), findsNothing);
    }
    expect(visible, [1, 2, 3]);
  });

  testWidgets('the widescreen collage rounds the outer and inner corners', (
    tester,
  ) async {
    await _pumpCollage(tester, 3);
    final size = tester.getSize(_frame);
    expect(size.width / size.height, closeTo(16 / 9, 0.001));
    expect(_photos, findsNWidgets(3));
    final rects = [
      for (var index = 0; index < 3; index++) tester.getRect(_photos.at(index)),
    ];
    final gutters = _gutters(rects).toList();
    expect(gutters, hasLength(greaterThanOrEqualTo(2)));
    expect(gutters, everyElement(closeTo(TenturaSpacing.photoGap, 0.001)));
    for (var index = 0; index < rects.length; index++) {
      _expectRoundCorners(tester, _photos.at(index));
    }
  });
}
