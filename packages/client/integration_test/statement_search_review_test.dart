// Reviewing a statement in a real browser: a note typed into the text field
// that has the DOM focus and sent with the keyboard, and a Russian phone with
// 200% text, where the review is reported by touch and closed undecided.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show goToPath, pumpSettleBounded, pumpUntil, pumpUntilVisible;
import 'support/statement_author_journey.dart' show browserIsEditing;
import 'support/statement_subject_journey.dart';

const _words = 'They restored the backups with me.\nTwice, at night.';
const _note = 'Please leave out the nights.';

final _field = find.byType(EditableText);
final _addNote = find.textContaining(
  RegExp(r'^Add a note to .+ \(optional\)$'),
);

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await pumpSettleBounded(tester);
}

Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var stop = 0; stop < 30; stop++) {
    if (labelHasPrimaryFocus(target) || ownsPrimaryFocus(target)) return;
    await _press(tester, LogicalKeyboardKey.tab);
  }
  fail('Tab never reaches $target');
}

/// Opens the review from its card with Enter.
Future<void> _enterReview(WidgetTester tester, Finder card) async {
  await goToPath(tester, kPathInbox);
  await pumpUntilVisible(tester, card);
  Focus.of(tester.element(card)).requestFocus();
  await pumpSettleBounded(tester);
  await _press(tester, LogicalKeyboardKey.enter);
}

Future<StatementDecision?> _decisionOnServer() async {
  final session = GetIt.I<StatementSessionCase>();
  await session.refreshReviews();
  return session.reviews.single.decision;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a note typed on the keyboard is kept by Done, sent with the confirmed '
    'approval, and read by the author',
    (tester) => withPendingReview(
      tester,
      runName: 'statement-review-note',
      words: _words,
      journey: (support, seed, _) async {
        final card = find.text('Review');
        await _enterReview(tester, card);
        await pumpUntilVisible(tester, find.text('Publish this statement?'));

        await _tabTo(tester, _addNote);
        await _press(tester, LogicalKeyboardKey.enter);
        await pumpUntilVisible(tester, _field);
        await _tabTo(tester, _field);
        await pumpUntil(
          tester,
          browserIsEditing,
          label: 'DOM focus on the note',
        );
        await tester.enterText(_field, _note);
        await tester.pump();
        await _tabTo(tester, find.text('Done'));
        await _press(tester, LogicalKeyboardKey.enter);

        await pumpUntilVisible(tester, find.text(_note));
        expect(_field, findsNothing);
        expect(browserIsEditing(), isFalse);
        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull);
        expect(focus, isNot(isA<FocusScopeNode>()), reason: 'On the note');
        expect(await _decisionOnServer(), isNull);

        await _tabTo(tester, find.text('Approve'));
        await _press(tester, LogicalKeyboardKey.enter);
        final confirm = find.text('Approve and send note');
        await pumpUntilVisible(tester, confirm);
        expect(await _decisionOnServer(), isNull);
        await _tabTo(tester, confirm);
        await _press(tester, LogicalKeyboardKey.enter);

        await pumpUntil(
          tester,
          () => confirm.evaluate().isEmpty && card.evaluate().isEmpty,
          label: 'the review and its card are gone',
        );
        expect(browserRoute().path, kPathInbox);
        expect(await _decisionOnServer(), StatementDecision.approved);

        await support.switchTo(seed.author);
        await goToPath(tester, kPathInbox);
        await touch(tester, find.text('Read note'));
        await pumpUntilVisible(tester, find.text(_note));
      },
    ),
  );

  testWidgets(
    'on a Russian phone with 200% text the review is read, reported by touch '
    'and closed undecided, with the focus back on its card',
    (tester) => withPendingReview(
      tester,
      runName: 'statement-review-ru',
      words: _words,
      locale: kLocalePreferenceRu,
      journey: (_, _, _) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final l10n = lookupL10n(const Locale('ru'));
        final card = find.text(l10n.activityStatementReview);
        await _enterReview(tester, card);

        final report = find.text(l10n.statementsReport);
        await pumpUntilVisible(tester, report);
        await tester.ensureVisible(find.text(_words).last);
        await pumpSettleBounded(tester);
        expect(find.text(_words).hitTestable(), findsOneWidget);
        await touch(tester, report);
        await pumpUntilVisible(
          tester,
          find.text(l10n.profileStatementReportSent),
        );
        expect(tester.takeException(), isNull);

        await browserBack(tester);
        await pumpUntil(
          tester,
          () => find.text(l10n.profileStatementReportSent).evaluate().isEmpty,
          label: 'the review closes',
        );
        await pumpSettleBounded(tester);
        expect(browserRoute().path, kPathInbox);
        expect(labelHasPrimaryFocus(card), isTrue);
        expect(await _decisionOnServer(), isNull);
      },
    ),
  );
}
