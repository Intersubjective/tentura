// #425: the clear (x) button was announced as "Delete", and the field had no
// label for screen readers.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/search_field_expectations.dart';
import 'history_read_all_search_wire_test.dart' show withWireHistorySearchField;

void main() {
  testWidgets('the field is labelled and its clear button says so', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await withWireHistorySearchField(tester, (field) async {
      final editable = searchEditable(field);
      final empty = tester.getSemantics(editable).label;
      await tester.enterText(field, 'couch');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Clear search'), findsOneWidget);
      expect(
        tester.getSemantics(editable),
        matchesSemantics(
          label: 'Search updates',
          isTextField: true,
          value: 'couch',
          hasTapAction: true,
          isFocusable: true,
          hasFocusAction: true,
          hasMoveCursorBackwardByCharacterAction: true,
          hasMoveCursorBackwardByWordAction: true,
          isEnabled: true,
          hasEnabledState: true,
        ),
      );
      expect(empty, 'Search updates');
      expectSharedSearch(field);
    });
    semantics.dispose();
  });
}
