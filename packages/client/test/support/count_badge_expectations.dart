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

  expect(
    (
      background: decoration.color,
      foreground: style.color,
      minHeight: pillRect.height >= 20,
      minWidth: pillRect.width >= 20,
      leftPadding: labelRect.left - pillRect.left,
      rightPadding: pillRect.right - labelRect.right,
    ),
    (
      background: background,
      foreground: foreground,
      minHeight: true,
      minWidth: true,
      leftPadding: 6.0,
      rightPadding: 6.0,
    ),
  );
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
