import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/platform/text_input_focus_web.dart';

import '../test/features/beacon_threads/fact_picker_sheet_test.dart'
    show openRequestFactSearch;
import '../test/features/capability/issue_741_search_keeps_typing_test.dart'
    show openEditLabelsSearch;
import '../test/features/contacts/contact_import_flow_test.dart'
    show withContactSearchField;
import '../test/features/updates/history_read_all_search_wire_test.dart'
    show withHistorySearchField;
import '../test/support/phone_surface.dart';
import '../test/support/search_field_expectations.dart';
import 'support/e2e_test_helpers.dart';

web.HTMLInputElement _domField(WidgetTester tester, Finder editable) {
  final node = tester.getSemantics(editable);
  final host = web.document.getElementById('flt-semantic-node-${node.id}');
  final inputs = host?.querySelectorAll(
    'input[data-semantics-role="text-field"]',
  );
  expect(inputs?.length, 1, reason: 'search owns one browser editable node');
  return inputs!.item(0)! as web.HTMLInputElement;
}

web.Element? _browserFocus() {
  var focused = web.document.activeElement;
  var nested = focused?.shadowRoot?.activeElement;
  while (nested != null) {
    focused = nested;
    nested = focused.shadowRoot?.activeElement;
  }
  return focused;
}

void _typeIntoBrowserFocus(web.HTMLInputElement input, String text) {
  expect(_browserFocus(), input, reason: 'the browser directs typing here');
  input
    ..value = text
    ..setSelectionRange(text.length, text.length)
    ..dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
}

final _hosts =
    <
      String,
      (
        String,
        Future<void> Function(WidgetTester, Future<void> Function(Finder)),
      )
    >{
      'Edit labels': (
        'Search',
        (tester, check) async {
          await openEditLabelsSearch(tester, const Locale('en'), kPhoneSurface);
          await check(find.byType(TextField));
        },
      ),
      'Updates History': ('Search updates', withHistorySearchField),
      'fact picker': (
        'Search facts',
        (tester, check) async {
          await check(await openRequestFactSearch(tester));
        },
      ),
      'contact import': (
        'Search contacts',
        (tester, check) async {
          SharedPreferences.setMockInitialValues({});
          await withContactSearchField(tester, check);
        },
      ),
    };

// The engine can name a non-container through a DOM text child or ARIA.
String? _domName(web.Element? node) =>
    node?.getAttribute('aria-label') ?? node?.textContent?.trim();

Future<void> _clearAndTypeAgain(
  WidgetTester tester,
  Finder field,
  web.HTMLInputElement input, {
  required String clearLabel,
  required String nextQuery,
}) async {
  final editable = searchEditable(field);
  // Scope Clear to the field: History may separately offer "Clear search"
  // in the empty results pane. That is not the focus-preserving suffix.
  final tooltip = find.descendant(
    of: field,
    matching: find.byTooltip(clearLabel),
  );
  expect(
    tooltip,
    findsOneWidget,
    reason: 'one localized Clear control in search',
  );
  final node = tester.getSemantics(tooltip);
  expect(node.tooltip == clearLabel || node.label == clearLabel, isTrue);
  final clear = web.document.getElementById('flt-semantic-node-${node.id}');
  expect(_domName(clear), clearLabel);
  if (clear == null) fail('The Clear control must have a DOM node');
  clear.dispatchEvent(
    web.MouseEvent(
      'click',
      web.MouseEventInit(bubbles: true, clientX: 1, clientY: 1),
    ),
  );
  await pumpUntil(
    tester,
    () =>
        _browserFocus() == input &&
        tester.widget<EditableText>(editable).controller.text.isEmpty,
    label:
        'Clear empties the query and returns focus to the same browser input',
  );
  expect(_domField(tester, editable), input);
  _typeIntoBrowserFocus(input, nextQuery);
  await pumpSettleBounded(tester);
  expect(tester.widget<EditableText>(editable).controller.text, nextQuery);
  expect(_browserFocus(), input);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  restoreTextInputFocusAfterSemanticsBlur();

  for (final MapEntry(key: name, value: (label, withHost)) in _hosts.entries) {
    testWidgets(
      '$name keeps its browser search label and accepts typing after Clear',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await withHost(tester, (field) async {
            final editable = searchEditable(field);
            final input = _domField(tester, editable);
            final emptyLabel = input.getAttribute('aria-label');
            input.focus();
            await pumpSettleBounded(tester);
            _typeIntoBrowserFocus(input, 'Calls');
            await pumpSettleBounded(tester);
            expect(
              tester.widget<EditableText>(editable).controller.text,
              'Calls',
            );
            final typedLabel = _domField(
              tester,
              editable,
            ).getAttribute('aria-label');
            await _clearAndTypeAgain(
              tester,
              field,
              input,
              clearLabel: 'Clear search',
              nextQuery: 'Parking',
            );
            expect(
              [emptyLabel, typedLabel, input.getAttribute('aria-label')],
              [label, label, label],
            );
            expectSharedSearch(field);
          });
        } finally {
          semantics.dispose();
        }
      },
    );
  }
}
