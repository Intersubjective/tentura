// Writing statements in a real browser: the text field's DOM focus, the
// keyboard, browser Back over an unsent text, touch, and the server's record
// of what was sent.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show pumpSettleBounded, pumpUntil, pumpUntilVisible, tapAndSettle;
import 'support/statement_author_journey.dart';

const _aboutHelper = 'They restored the backups with me.';
const _aboutMe = 'I repair bicycles on Sundays.';

/// The composer's own field: the profile has a private note field, too.
final _field = find.descendant(
  of: find.byType(TenturaSheetBody),
  matching: find.byType(EditableText),
);
final _prompt = find.byType(TenturaConfirmDialog);

String _draft(WidgetTester tester) =>
    tester.widget<EditableText>(_field).controller.text;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await pumpSettleBounded(tester);
}

Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var stop = 0; stop < 25; stop++) {
    if (labelHasPrimaryFocus(target)) return;
    await _press(tester, LogicalKeyboardKey.tab);
  }
  fail('Tab never reaches $target');
}

Future<void> _expectEditing(WidgetTester tester) async {
  await pumpUntilVisible(tester, _field);
  await pumpUntil(tester, browserIsEditing, label: 'DOM focus on the text');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a statement about another person is written with the keyboard, survives '
    'browser Back and is submitted once',
    (tester) => asStatementAuthor(
      tester,
      runName: 'statement-composer-named',
      path: (seed) => '$kPathProfileView/${seed.helper.userId}',
      journey: (_, session) async {
        final entry = find.textContaining(
          RegExp('^Write about '),
          skipOffstage: false,
        );
        await pumpUntilVisible(tester, entry);
        await tester.ensureVisible(entry);
        await pumpSettleBounded(tester);
        final address = browserRoute();

        Future<void> openWithEnter() async {
          Focus.of(tester.element(entry)).requestFocus();
          await tester.pump();
          await _press(tester, LogicalKeyboardKey.enter);
          await _expectEditing(tester);
        }

        void expectReturned() {
          expect(_field, findsNothing);
          expect(browserRoute(), address);
          expect(labelHasPrimaryFocus(entry), isTrue);
          expect(browserIsEditing(), isFalse);
        }

        await openWithEnter();
        await browserBack(tester);
        await pumpSettleBounded(tester);
        expect(_prompt, findsNothing);
        expectReturned();

        await openWithEnter();
        await tester.enterText(_field, _aboutHelper);
        await tester.pump();
        for (final discard in [false, true]) {
          await browserBack(tester);
          await pumpSettleBounded(tester);
          expect(_prompt, findsOneWidget);
          expect(browserRoute(), address);
          final dialog = tester.widget<TenturaConfirmDialog>(_prompt);
          await tapAndSettle(
            tester,
            find.descendant(
              of: _prompt,
              matching: find.text(
                discard ? dialog.confirmLabel! : dialog.cancelLabel!,
              ),
            ),
          );
          expect(_prompt, findsNothing);
          if (!discard) expect(_draft(tester), _aboutHelper);
        }
        expectReturned();
        await session.refreshOwnStatements();
        expect(session.ownStatements, isEmpty);

        await openWithEnter();
        await tester.enterText(_field, _aboutHelper);
        await tester.pump();
        await _tabTo(tester, find.text('Related Requests'));
        await _press(tester, LogicalKeyboardKey.enter);
        final noLink = find.text('Continue without a link');
        await pumpUntilVisible(tester, noLink);
        await _tabTo(tester, noLink);
        await _press(tester, LogicalKeyboardKey.enter);
        expect(noLink, findsNothing);
        expect(_draft(tester), _aboutHelper);
        await _tabTo(tester, find.text('Send for approval'));
        await _press(tester, LogicalKeyboardKey.enter);
        await pumpUntil(
          tester,
          () => _field.evaluate().isEmpty,
          label: 'the composer closes after sending',
        );
        await pumpSettleBounded(tester);

        expectReturned();
        await session.refreshOwnStatements();
        final own = session.ownStatements.single;
        expect(own.text, _aboutHelper);
        expect(own.requestId, isNull);
      },
    ),
  );

  testWidgets(
    'a statement about myself is published by touch and shown on the profile',
    (tester) => asStatementAuthor(
      tester,
      runName: 'statement-composer-self',
      path: (_) => kPathProfile,
      journey: (_, session) async {
        Future<void> touch(Finder target) async {
          // To the middle: at the top edge the app bar takes the touch.
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: 0.5,
          );
          await pumpSettleBounded(tester);
          await tester.tap(target); // A touch pointer by default.
          await pumpSettleBounded(tester);
        }

        final entry = find.text('Add a statement', skipOffstage: false);
        await pumpUntilVisible(tester, entry);
        await touch(entry);
        await _expectEditing(tester);
        await tester.enterText(_field, _aboutMe);
        await tester.pump();
        await touch(find.text('Publish'));

        await pumpUntil(
          tester,
          () => _field.evaluate().isEmpty,
          label: 'the composer closes after publishing',
        );
        await pumpUntilVisible(
          tester,
          find.text(_aboutMe, skipOffstage: false),
        );
        await session.refreshOwnStatements();
        expect(session.ownStatements.single.text, _aboutMe);
      },
    ),
  );
}
