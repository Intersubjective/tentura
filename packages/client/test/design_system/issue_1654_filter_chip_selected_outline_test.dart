import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_filter_chip_row.dart';
import 'package:tentura/design_system/tentura_theme.dart';

void main() {
  testWidgets('Refs #1654: selected filter chip keeps an outline', (
    tester,
  ) async {
    final row = TenturaFilterChipRow<int>();
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: row.build(
              context,
              items: const [
                (value: 0, label: 'Active', count: 0),
                (value: 1, label: 'Mine', count: 0),
              ],
              selected: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    final selected = tester.widget<FilterChip>(find.byType(FilterChip).first);
    expect(selected.selected, isTrue);
    expect(selected.side, isNotNull);
    expect(selected.side!.color, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
