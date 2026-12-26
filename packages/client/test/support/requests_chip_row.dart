// The Requests filter chip row as a person sees it, shared by the widget test
// and the web integration test.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Finder get requestsFilterRow => find.byKey(TenturaFilterChipRow.scrollKey);

/// The whole chip carrying [label], not just its text.
Finder requestsFilterChip(String label) => find.ancestor(
  of: find.descendant(of: requestsFilterRow, matching: find.text(label)),
  matching: find.byType(FilterChip),
);

/// The overlay [TenturaEdgeFadedRow] paints over the `start` or `end` edge of
/// the chip row while chips are hidden past that edge.
Finder requestsFilterRowFade(String edge) => find.descendant(
  of: find.ancestor(
    of: requestsFilterRow,
    matching: find.byType(TenturaEdgeFadedRow),
  ),
  matching: find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> && key.value.endsWith('.fade_$edge');
  }, description: '$edge edge fade of the Requests chip row'),
);

ScrollPosition requestsFilterRowPosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: requestsFilterRow,
        matching: find.byType(Scrollable),
      ),
    )
    .position;

bool isWhollyInFilterRow(WidgetTester tester, String label) {
  final row = tester.getRect(requestsFilterRow).inflate(0.5);
  final chip = tester.getRect(requestsFilterChip(label));
  return row.contains(chip.topLeft) && row.contains(chip.bottomRight);
}

/// Touch-drags the row sideways; a negative [dx] moves towards its end.
Future<void> dragRequestsFilterRow(WidgetTester tester, double dx) async {
  await tester.drag(requestsFilterRow, Offset(dx, 0));
  await settleRequestsFilterRow(tester);
}

/// Bounded, because the web app's shell may animate continuously.
Future<void> settleRequestsFilterRow(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(tester.takeException(), isNull);
}
