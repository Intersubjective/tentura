import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/beacon_threads/fact_picker_sheet_test.dart'
    show openRequestFactSearch;
import '../../support/min_interactive_hit.dart';
import '../../support/phone_surface.dart';
import '../../support/search_field_expectations.dart';

// Exercise the component in the real picker, observing exactly what crosses
// the host callback boundary (no debouncer between the search and setQuery).
EditableText _editable(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(searchEditable(field));

void main() {
  testWidgets(
    'search under the Tentura theme is 48 pixels high with rounded ends',
    (tester) async {
      final field = await openRequestFactSearch(tester);
      final height = tester.getSize(find.byType(InputDecorator)).height;
      final decorator = tester.widget<InputDecorator>(
        find.byType(InputDecorator),
      );
      final decoration = decorator.decoration.applyDefaults(
        Theme.of(tester.element(field)).inputDecorationTheme,
      );
      expect(height, 48.0);
      expect(
        decoration.enabledBorder ?? decoration.border,
        isA<OutlineInputBorder>().having(
          (border) => border.borderRadius,
          'radius',
          BorderRadius.circular(24),
        ),
      );
      expectSharedSearch(field);
    },
  );

  testWidgets(
    'composing edits preserve the text and range without dispatching until commit',
    (tester) async {
      final updates = <String>[];
      final composing = [
        for (final text in ['n', 'ni'])
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
            composing: TextRange(start: 0, end: text.length),
          ),
      ];
      final callbackLogs = <List<String>>[];
      final theme = ValueNotifier(false);
      addTearDown(theme.dispose);
      final field = await openRequestFactSearch(
        tester,
        alternateTheme: theme,
        onQuery: updates.add,
      );
      await tester.showKeyboard(field);
      for (final value in [
        ...composing,
        const TextEditingValue(
          text: '你',
          selection: TextSelection.collapsed(offset: 1),
        ),
      ]) {
        final client = tester.testTextInput.log.lastWhere(
          (call) => call.method == 'TextInput.setClient',
        );
        final clientId = (client.arguments as List<dynamic>).first as int;
        expect(clientId, greaterThan(0));
        // Deliver the platform's message to the live text-input client,
        // never assign the TextEditingController from the test.
        const channel = SystemChannels.textInput;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall(
              'TextInputClient.updateEditingState',
              [clientId, value.toJSON()],
            ),
          ),
          null,
        );
        await tester.pump();
        theme.value = !theme.value;
        await tester.pump();
        expect(_editable(tester, field).controller.value, value);
        callbackLogs.add(List.of(updates));
      }
      expect(callbackLogs, [
        <String>[],
        <String>[],
        ['你'],
      ]);
      expectSharedSearch(field);
    },
  );

  testWidgets(
    'Latin edits and Clear update the query without replacing the selected controller',
    (tester) async {
      final updates = <String>[];
      final theme = ValueNotifier(false);
      addTearDown(theme.dispose);
      final field = await openRequestFactSearch(
        tester,
        alternateTheme: theme,
        onQuery: updates.add,
      );
      final journey = SearchClearJourney(tester, field);
      await tester.showKeyboard(field);
      final controller = _editable(tester, field).controller;
      for (final text in ['c', 'couch']) {
        tester.testTextInput.enterText(text);
        await tester.pump();
      }
      const selection = TextSelection(baseOffset: 1, extentOffset: 4);
      tester.testTextInput.updateEditingValue(
        controller.value.copyWith(selection: selection),
      );
      await tester.pump();
      theme.value = true;
      await tester.pump();
      expect(_editable(tester, field).controller, same(controller));
      expect(controller.selection, selection);
      expect(_editable(tester, field).focusNode.hasFocus, isTrue);
      await journey.tap();
      await tester.pump();
      expect(_editable(tester, field).controller, same(controller));
      expect(controller.selection, const TextSelection.collapsed(offset: 0));
      expect(_editable(tester, field).focusNode.hasFocus, isTrue);
      expect(updates, ['c', 'couch', '']);
      expectSharedSearch(field);
      journey.expectReset();
    },
  );

  testWidgets(
    'RU phone: the search clear suffix keeps a 48 dp hit through the bottom edge',
    (tester) async {
      await usePhoneSurface(tester);
      final updates = <String>[];
      final field = await openRequestFactSearch(tester, onQuery: updates.add);
      await tester.showKeyboard(field);
      for (final text in ['q', 'query']) {
        tester.testTextInput.enterText(text);
        await tester.pump();
      }
      final clear = find.descendant(
        of: field,
        matching: find.byType(IconButton),
        matchRoot: true,
      );
      expectMinSemanticsHit(tester, clear);
      await tapNearBottomEdge(tester, clear);
      await tester.pump();
      expect(updates, ['q', 'query', '']);
      expectSharedSearch(field);
    },
  );
}
