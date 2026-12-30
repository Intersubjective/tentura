import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

void expectRowThumbnailGeometry(
  WidgetTester tester, {
  required Finder photo,
  required Finder title,
  required Finder trailingAction,
}) {
  final size = tester.element(photo).tt.activityRowThumbnailSize;
  final rect = tester.getRect(photo);
  expect(rect.size, Size.square(size));
  expect(rect.left, greaterThan(tester.getTopLeft(title).dx));
  expect(rect.right, lessThanOrEqualTo(tester.getTopLeft(trailingAction).dx));
}

void expectThumbnailCorners(WidgetTester tester, Finder photo) {
  final clip = tester.widget<ClipRRect>(
    find.descendant(of: photo, matching: find.byType(ClipRRect)),
  );
  expect(clip.clipBehavior, isNot(Clip.none));
  final frame = tester.widget<DecoratedBox>(
    find.descendant(
      of: photo,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.position == DecorationPosition.foreground &&
            widget.decoration is BoxDecoration,
      ),
    ),
  );
  final decoration = frame.decoration as BoxDecoration;
  expect(decoration.border, isNotNull, reason: 'The photo keeps its hairline');
  const radius = 12.0;
  final corners = BorderRadius.circular(radius);
  expect(
    (
      component: tester.widget<TenturaPhoto>(photo).radius,
      clip: clip.borderRadius,
      hairline: decoration.borderRadius,
    ),
    (component: radius, clip: corners, hairline: corners),
  );
}
