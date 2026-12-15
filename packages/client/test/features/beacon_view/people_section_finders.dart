import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Finder peopleSectionHeader(String label) => find.byWidgetPredicate(
  (widget) => widget is TenturaSectionHeader && widget.label == label,
  description: 'the "$label" section header',
);

int? peopleSectionCount(WidgetTester tester, Finder header) {
  expect(header, findsOneWidget);
  final badge = find.descendant(
    of: header,
    matching: find.byType(TenturaCountBadge),
  );
  if (badge.evaluate().isEmpty) return null;
  final label = find.descendant(of: badge, matching: find.byType(Text));
  return int.parse(tester.widget<Text>(label).data ?? '');
}
