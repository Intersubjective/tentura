// Statements in Activity in a real browser: a review that disappears under
// the reader, where the browser's focus goes then, the server's links in the
// address bar, and a private response by touch.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show
        goToPath,
        launchApp,
        pumpSettleBounded,
        pumpUntil,
        pumpUntilVisible,
        uniqueRunId;
import 'support/statement_browser_support.dart';

const _phone = Size(375, 667);
const _words = 'They restored the backups with me.';
const _note = 'Please leave out the backups.';
const _reviewLabel = 'About you · Review requested';

/// Runs [journey] with a review of [_words] waiting for the helper.
Future<void> _withPendingReview(
  WidgetTester tester, {
  required String runName,
  required Future<void> Function(
    StatementBrowserSupport support,
    StatementSeed seed,
    String revisionId,
  )
  journey,
}) async {
  await launchApp(app.main);
  await resizeViewport(tester, _phone);
  final semantics = tester.ensureSemantics();
  final support = StatementBrowserSupport(
    client: http.Client(),
    pageOrigin: Uri.base,
    serverName: kServerName,
    qaToken: const String.fromEnvironment('QA_AUTH_TOKEN'),
  );
  await support.signOut();
  try {
    await support.withCleanup(() async {
      final seed = await support.seed(
        runId: uniqueRunId(runName),
        statements: const [
          SeedStatement(
            by: StatementSeedRole.author,
            about: StatementSeedRole.helper,
            text: _words,
            pending: true,
          ),
        ],
      );
      await support.switchTo(seed.helper);
      await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
      final session = GetIt.I<StatementSessionCase>();
      await session.refreshReviews();
      try {
        await journey(support, seed, session.reviews.single.revisionId);
      } finally {
        await GetIt.I<RootRouter>().replaceAll([const AuthLoginRoute()]);
        await tester.pump(const Duration(milliseconds: 150));
      }
    });
  } finally {
    semantics.dispose();
  }
}

Future<void> _touch(WidgetTester tester, Finder target) async {
  await pumpUntilVisible(tester, target);
  await tester.ensureVisible(target);
  await pumpSettleBounded(tester);
  await tester.tap(target); // A touch pointer by default.
  await pumpSettleBounded(tester);
}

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
    (tester) => _withPendingReview(
      tester,
      runName: 'statement-activity-loss',
      journey: (support, seed, _) async {
        await goToPath(tester, kPathInbox);
        await pumpUntilVisible(tester, find.text(_reviewLabel));
        await _touch(tester, find.text('Review'));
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

        await _touch(tester, find.text('Requests').last);
        _expectForgotten('on another tab');
        await browserBack(tester);
        await pumpSettleBounded(tester);
        _expectForgotten('after browser Back');
      },
    ),
  );

  testWidgets(
    'the browser focus stays in Activity when the focused card is withdrawn',
    (tester) => _withPendingReview(
      tester,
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
    (tester) => _withPendingReview(
      tester,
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
          ),
        );
        expect(browserRoute().path, kPathInbox);
        _expectForgotten('after following the link again');
      },
    ),
  );

  testWidgets(
    'the author reads a private response by touch and returns to Activity',
    (tester) => _withPendingReview(
      tester,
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

        await _touch(tester, action);
        await pumpUntilVisible(tester, find.text(_note));
        expect(find.text('What you wrote'), findsOneWidget);
        await _touch(tester, find.text('Close'));
        await _untilGone(tester, find.text(_note), 'the response closes');
        expect(action.hitTestable(), findsOneWidget);
        expect(browserRoute().path, kPathInbox);
      },
    ),
  );
}
