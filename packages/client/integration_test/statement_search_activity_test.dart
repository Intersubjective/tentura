// Statements in Activity in a real browser: a review that disappears under
// the reader, where the browser's focus goes then, the server's links in the
// address bar, and a private response by touch.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';

import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show goToPath, pumpSettleBounded, pumpUntil, pumpUntilVisible;
import 'support/statement_subject_journey.dart';

const _words = 'They restored the backups with me.';
const _note = 'Please leave out the backups.';
const _reviewLabel = 'About you · Review requested';

Future<void> _untilGone(WidgetTester tester, Finder target, String label) =>
    pumpUntil(tester, () => target.evaluate().isEmpty, label: label);

/// What a screen reader finds in this page.
String _spoken() {
  final host = web.document.querySelector('flt-semantics-host');
  final labelled = host?.querySelectorAll('[aria-label]');
  return [
    host?.textContent ?? '',
    for (var index = 0; index < (labelled?.length ?? 0); index++)
      (labelled!.item(index)! as web.Element).getAttribute('aria-label')!,
  ].join('\n');
}

void _expectForgotten(String moment) {
  expect(find.textContaining(_words, skipOffstage: false), findsNothing);
  expect(_spoken(), isNot(contains(_words)), reason: moment);
}

/// The element that has the browser's focus, or null when it is the page.
web.Element? _browserFocus() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element?.localName == 'body' ? null : element;
}

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a review withdrawn while it is open closes and is not brought back by '
    'the tabs or browser Back',
    (tester) => withPendingReview(
      tester,
      words: _words,
      runName: 'statement-activity-loss',
      journey: (support, seed, _) async {
        await goToPath(tester, kPathInbox);
        await pumpUntilVisible(tester, find.text(_reviewLabel));
        await touch(tester, find.text('Review'));
        await pumpUntilVisible(tester, find.text(_words).hitTestable());

        await support.withdrawBehind(seed.helper);
        await _untilGone(
          tester,
          find.textContaining(_words, skipOffstage: false),
          'the withdrawn review leaves the screen',
        );
        await pumpSettleBounded(tester);
        expect(find.text(_reviewLabel), findsNothing);
        expect(browserRoute().path, kPathInbox);
        _expectForgotten('after the loss');

        await touch(tester, find.text('Requests').last);
        _expectForgotten('on another tab');
        await browserBack(tester);
        await pumpSettleBounded(tester);
        _expectForgotten('after browser Back');
      },
    ),
  );

  testWidgets(
    'the browser focus stays in Activity when the focused card is withdrawn',
    (tester) => withPendingReview(
      tester,
      words: _words,
      runName: 'statement-activity-focus',
      journey: (support, seed, _) async {
        await goToPath(tester, kPathInbox);
        final action = find.text('Review');
        await pumpUntilVisible(tester, action);
        Focus.of(tester.element(action)).requestFocus();
        await pumpSettleBounded(tester);
        expect(_browserFocus(), isNotNull);

        await support.withdrawBehind(seed.helper);
        await _untilGone(tester, action, 'the withdrawn card disappears');
        await pumpSettleBounded(tester);
        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull);
        expect(focus, isNot(isA<FocusScopeNode>()));
        expect(_browserFocus(), isNotNull, reason: 'Not lost to the page');
        _expectForgotten('after the loss');
      },
    ),
  );

  testWidgets(
    'the address in a notification opens the review over Activity, and a '
    'withdrawn one gives a general message',
    (tester) => withPendingReview(
      tester,
      words: _words,
      runName: 'statement-activity-link',
      journey: (support, seed, revisionId) async {
        final link = '#$kPathInbox?statementReview=$revisionId';
        await goToPath(tester, kPathSettings);
        web.window.location.hash = link;
        final words = find.text(_words).hitTestable();
        await pumpUntilVisible(tester, words);
        expect(find.text(_reviewLabel).hitTestable(), findsNothing);

        await tester.binding.handlePopRoute();
        await pumpSettleBounded(tester);
        expect(find.text(_reviewLabel).hitTestable(), findsOneWidget);
        expect(browserRoute().path, kPathInbox);

        await support.withdrawBehind(seed.helper);
        await _untilGone(
          tester,
          find.text(_reviewLabel),
          'the withdrawn card disappears',
        );
        await goToPath(tester, kPathSettings);
        web.window.location.hash = link;
        await pumpUntilVisible(
          tester,
          find.textContaining(
            RegExp("available|(couldn|can)['’]t (show|open)"),
            findRichText: true,
          ),
        );
        expect(browserRoute().path, kPathInbox);
        _expectForgotten('after following the link again');
      },
    ),
  );

  testWidgets(
    'the author reads a private response by touch and returns to Activity',
    (tester) => withPendingReview(
      tester,
      words: _words,
      runName: 'statement-activity-response',
      journey: (support, seed, revisionId) async {
        await GetIt.I<StatementSessionCase>().decide(
          revisionId: revisionId,
          decision: StatementDecision.declined,
          note: _note,
        );
        await support.switchTo(seed.author);
        await goToPath(tester, kPathInbox);
        final action = find.text('Read note');
        await pumpUntilVisible(tester, action);
        expect(find.textContaining(_note), findsNothing);
        expect(_spoken(), isNot(contains(_note)));

        await touch(tester, action);
        await pumpUntilVisible(tester, find.text(_note));
        expect(find.text('What you wrote'), findsOneWidget);
        await touch(tester, find.text('Close'));
        await _untilGone(tester, find.text(_note), 'the response closes');
        expect(action.hitTestable(), findsOneWidget);
        expect(browserRoute().path, kPathInbox);
      },
    ),
  );
}
