import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/widget/rejection_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

web.Element? _focusedElement() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Enter adds a line to the Activity dismissal note', (
    tester,
  ) async {
    final result = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => unawaited(
                showInboxDismissDialog(context).then(result.complete),
              ),
              child: const Text('Open note'),
            ),
          ),
        ),
      ),
    );

    await tapAndSettle(tester, find.text('Open note'));
    final dialog = find.byType(AlertDialog);
    final field = find.descendant(
      of: dialog,
      matching: find.byType(EditableText),
    );
    await tapAndSettle(tester, field);
    await pumpUntil(
      tester,
      () => _focusedElement()?.localName == 'textarea',
      label: 'Chrome focus on the inbox note',
    );
    await binding.takeScreenshot('type-inbox-note');
    const note = 'First line\nSecond line';
    await pumpUntil(
      tester,
      () => tester.widget<EditableText>(field).controller.text == note,
      label: 'Chrome inserts a newline into the inbox note',
    );
    expect(result.isCompleted, isFalse);
    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'OK'));
    expect(dialog, findsNothing);
    expect(result.isCompleted, isTrue);
    expect(await result.future, note);
  });

  testWidgets('Enter inserts a newline and Ctrl+Enter submits the prompt', (
    tester,
  ) async {
    const initialText = 'First line';
    const multilineText = '$initialText\n';
    final submissions = <String>[];
    final result = Completer<int?>();
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => unawaited(
                TenturaTextPromptDialog.show<int>(
                  context: context,
                  title: 'Add a note',
                  fieldLabel: 'Note',
                  maxLength: 100,
                  confirmLabel: 'Save',
                  initialValue: initialText,
                  maxLines: 3,
                  onSubmit: (text) async {
                    submissions.add(text);
                    return 42;
                  },
                ).then(result.complete),
              ),
              child: const Text('Open prompt'),
            ),
          ),
        ),
      ),
    );

    await tapAndSettle(tester, find.text('Open prompt'));
    final dialog = find.byType(AlertDialog);
    final field = find.descendant(
      of: dialog,
      matching: find.byType(EditableText),
    );
    await tapAndSettle(tester, field);
    await pumpUntil(
      tester,
      () => _focusedElement()?.localName == 'textarea',
      label: 'Chrome focus on the multiline editor',
    );
    String fieldText() => tester.widget<EditableText>(field).controller.text;
    expect(fieldText(), initialText);

    // The host callback sends trusted WebDriver keys. A synthetic DOM
    // KeyboardEvent cannot trigger Chrome's default textarea editing.
    await binding.takeScreenshot('press-enter');
    await pumpUntil(
      tester,
      () => fieldText() == multilineText,
      label: 'Chrome inserts a newline into the Flutter text field',
    );
    expect(submissions, isEmpty);
    expect(result.isCompleted, isFalse);
    expect(dialog, findsOneWidget);

    await binding.takeScreenshot('press-control-enter');
    await pumpUntil(
      tester,
      () => result.isCompleted && dialog.evaluate().isEmpty,
      label: 'Ctrl+Enter submits and closes the multiline prompt',
    );
    expect(submissions, [multilineText]);
    expect(await result.future, 42);
  });
}
