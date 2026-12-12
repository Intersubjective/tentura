import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'typography_expectations.dart';

Finder countBadgePill(Finder badge) =>
    find.descendant(of: badge, matching: find.byType(DecoratedBox));

void expectCountBadge(
  WidgetTester tester, {
  required Finder badge,
  required String count,
  required Color background,
  required Color foreground,
}) {
  expect(badge, findsOneWidget);
  final pill = countBadgePill(badge);
  final label = find.descendant(of: badge, matching: find.text(count));
  expect(label, findsOneWidget);
  final decoration =
      tester.widget<DecoratedBox>(pill).decoration as BoxDecoration;
  final style = tester.renderObject<RenderParagraph>(label).text.style!;
  final pillRect = tester.getRect(pill);
  final labelRect = tester.getRect(label);

  expect(decoration.color, background);
  expect(style.color, foreground);
  expect(pillRect.height, greaterThanOrEqualTo(20));
  // Even a narrow glyph is centered in the 20 px minimum-width pill.
  final expectedWidth = math.max(20.0, labelRect.width + 2 * 6);
  final expectedSideGap = (expectedWidth - labelRect.width) / 2;
  expect(pillRect.width, closeTo(expectedWidth, 1e-6));
  expect(labelRect.left - pillRect.left, closeTo(expectedSideGap, 1e-6));
  expect(pillRect.right - labelRect.right, closeTo(expectedSideGap, 1e-6));
  expectRobotoFlexStyle(style, size: 12, lineHeight: 16, weight: 600);
  expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
}

Finder countBadgeWithLabel(String count) => find.ancestor(
  of: find.text(count),
  matching: find.byType(TenturaCountBadge),
);

Finder sectionHeaderCountBadge(String title, String count) => find.descendant(
  of: find.ancestor(
    of: find.text(title),
    matching: find.byType(TenturaSectionHeader),
  ),
  matching: countBadgeWithLabel(count),
);
