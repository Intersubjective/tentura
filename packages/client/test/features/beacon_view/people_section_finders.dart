import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';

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

/// Opens the ⋮ menu of a person's card in People ([card], default the only
/// one): access details, the forward path, role and ending participation.
Future<void> openPersonCardMenu(WidgetTester tester, {Finder? card}) async {
  final button = find.byType(PersonMenuButton);
  final target = card == null
      ? button
      : find.descendant(of: card, matching: button);
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
