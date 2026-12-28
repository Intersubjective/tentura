import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../test/support/keyboard_focus.dart';
import 'support/e2e_test_helpers.dart';
import 'support/reveal_forward_recipient.dart';
import 'support/statement_author_journey.dart' show browserIsEditing;

Future<void> _activate(WidgetTester tester, Finder target) async {
  await pumpUntilVisible(tester, target);
  for (var i = 0; i < 30; i++) {
    if (ownsPrimaryFocus(target) || labelHasPrimaryFocus(target)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpSettleBounded(tester);
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('Could not reach $target from the keyboard');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Keyboard review keeps a saved note when another recipient is removed',
    (tester) async {
      await launchApp(app.main);
      final first = await bootstrapFixture(runId: uniqueRunId('recipient-one'));
      final second = await bootstrapFixture(
        runId: uniqueRunId('recipient-two'),
        authorEmail: first.authorEmail,
      );
      await loginAs(tester, first.authorEmail);
      final request = await createPublishedBeacon(
        title: uniqueRequestTitle('Review recipients'),
      );
      await goToDeepLink(tester, '$kPathForwardBeacon/$request');
      final a = first.helperUserId;
      final b = second.helperUserId;
      for (final id in [a, b]) {
        final checkbox = await revealForwardRecipientCheckbox(tester, id);
        await tester.tap(checkbox);
        await pumpSettleBounded(tester);
      }
      await _activate(tester, find.byKey(TestIds.key(TestIds.forwardSubmit)));
      final rowA = find.byKey(ForwardSendForm.recipientKey(a));
      final rowB = find.byKey(ForwardSendForm.recipientKey(b));
      await pumpUntilVisible(tester, rowA);
      expect(rowB, findsOneWidget);
      final l10n = L10n.of(tester.element(rowA))!;
      const note = 'The spare keys are here';
      final editor = find.descendant(
        of: rowB,
        matching: find.byType(EditableText),
      );
      Future<void> edit(String text, String action) async {
        await _activate(tester, find.byKey(ForwardSendForm.noteButtonKey(b)));
        await pumpUntilVisible(tester, editor);
        for (
          var i = 0;
          i < 25 && !ownsPrimaryFocus(editor) && !labelHasPrimaryFocus(editor);
          i++
        ) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(
          ownsPrimaryFocus(editor) || labelHasPrimaryFocus(editor),
          isTrue,
        );
        await pumpUntil(
          tester,
          browserIsEditing,
          label: 'DOM focus in the recipient note',
        );
        await tester.enterText(editor, text);
        await tester.pump();
        await _activate(
          tester,
          find.descendant(
            of: find.byType(ForwardSendForm),
            matching: find.text(action),
          ),
        );
        expect(editor, findsNothing);
        expect(
          find.descendant(of: rowB, matching: find.text(note)),
          findsOneWidget,
        );
      }

      await edit(note, l10n.buttonSave);
      await edit('Discard this', l10n.buttonCancel);
      await _activate(tester, find.byKey(ForwardSendForm.removeKey(a)));
      expect(rowA, findsNothing);
      expect(
        find.descendant(of: rowB, matching: find.text(note)),
        findsOneWidget,
      );
      final send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));
      expect(
        find.descendant(of: send, matching: find.text(l10n.forwardToCount(1))),
        findsOneWidget,
      );
      await _activate(tester, send);
      await pumpUntil(
        tester,
        () => rowB.evaluate().isEmpty,
        label: 'Confirmed recipients leave the review sheet',
      );
    },
  );
}
