// Managing statements in a real browser: the retired address and a reload,
// touch, browser Back over an unsent edit, and the server's own list.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show pumpSettleBounded, pumpUntil, pumpUntilVisible;
import 'support/statement_author_journey.dart';

const _statementsPath = '/settings/statements';
const _retiredPath = '/settings/routing-mute';
const _inspectionTab = 'statements-inspection';
const _written = 'They restored the backups with me.';
const _edited = 'They restored the backups with me, twice.';
const _aboutMe = 'I repair bicycles on Sundays.';

final _field = find.byType(EditableText);
final _prompt = find.byType(TenturaConfirmDialog);

Future<void> _touch(WidgetTester tester, Finder target) async {
  await pumpUntilVisible(tester, target);
  await tester.ensureVisible(target);
  await pumpSettleBounded(tester);
  await tester.tap(target); // A touch pointer by default.
  await pumpSettleBounded(tester);
}

/// Opens the author's list by the retired path inside the running app; the
/// reload test loads that address as a browser does.
Future<void> _openWritten(WidgetTester tester) async {
  // The address changes on the way, so the arrival is awaited by its title.
  unawaited(GetIt.I<RootRouter>().navigatePath(_retiredPath));
  await pumpUntilVisible(tester, find.text('Statements'));
  expect(browserRoute().path, _statementsPath);
  await _touch(tester, find.text('Written by me'));
  await pumpUntilVisible(tester, find.text(_written));
}

Future<void> _write(StatementSessionCase session, String subjectId) =>
    session.submit(
      session.newSubmission(subjectId: subjectId, text: _written),
    );

/// The author and the subject of a statement [_written] long enough ago for
/// the server to take an edit. The runner seeds them.
({String author, String helper}) _settledPair() {
  const pair = String.fromEnvironment('QA_SETTLED_STATEMENT_PAIR');
  expect(pair, isNotEmpty, reason: 'The runner must seed the statement');
  final [author, helper] = pair.split(' ');
  return (author: author, helper: helper);
}

Future<List<String>> _onServer(StatementSessionCase session) async {
  await session.refreshOwnStatements();
  return [for (final own in session.ownStatements) own.text];
}

Future<void> main() async {
  // Keep the driver alive in the original tab while another one loads and
  // reloads the production app.
  if (Uri.base.queryParameters.containsKey(_inspectionTab)) {
    await app.main();
    WidgetsBinding.instance.ensureSemantics();
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'loading the retired address and reloading the page show Statements',
    (tester) => asStatementAuthor(
      tester,
      runName: 'statement-management-reload',
      journey: (_, session) async {
        await session.submit(
          session.newSubmission(subjectId: null, text: _aboutMe),
        );
        final address = Uri.parse(web.window.location.href).replace(
          queryParameters: {_inspectionTab: ''},
          fragment: _retiredPath,
        );
        final tab = web.window.open(address.toString(), '_blank');
        expect(tab, isNotNull, reason: 'Chrome opens the inspection tab');

        /// What a screen reader finds in the other tab.
        String spoken() {
          final host = tab!.document.querySelector('flt-semantics-host');
          final labelled = host?.querySelectorAll('[aria-label]');
          return [
            host?.textContent ?? '',
            for (var index = 0; index < (labelled?.length ?? 0); index++)
              (labelled!.item(index)! as web.Element).getAttribute(
                'aria-label',
              )!,
          ].join('\n');
        }

        // Chrome suspends frames in this, now hidden, tab: do not pump it.
        Future<void> untilStatementsShow(String moment) async {
          final deadline = DateTime.now().add(const Duration(seconds: 60));
          while (DateTime.now().isBefore(deadline)) {
            if ([
              'Statements',
              'Written by me',
              _aboutMe,
            ].every(spoken().contains)) {
              return;
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          fail(
            'No Statements page $moment, at ${tab!.location.hash}: ${spoken()}',
          );
        }

        try {
          await untilStatementsShow('after loading the retired address');
          expect(tab!.location.hash, '#$_statementsPath');

          const marker = 'data-before-reload';
          tab.document.documentElement!.setAttribute(marker, '');
          tab.location.reload();
          await Future.doWhile(() async {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            return tab.document.documentElement?.hasAttribute(marker) ?? true;
          }).timeout(const Duration(seconds: 20));
          await untilStatementsShow('after a reload');
          expect(tab.location.hash, '#$_statementsPath');
        } finally {
          tab!.close(); // The driver draws again once it is in front.
        }
      },
    ),
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a statement about another person is edited and then withdrawn by touch',
    (tester) => asStatementAuthor(
      tester,
      runName: 'statement-management-touch',
      emails: _settledPair(),
      journey: (_, session) async {
        expect(await _onServer(session), [_written]);
        await _openWritten(tester);

        await _touch(tester, find.text('Edit'));
        await pumpUntilVisible(tester, _field);
        await tester.enterText(_field, _edited);
        await tester.pump();
        await _touch(tester, find.text('Send for approval'));
        await pumpUntil(
          tester,
          () => _field.evaluate().isEmpty,
          label: 'the composer closes after sending',
        );
        await pumpUntilVisible(tester, find.text(_edited));
        expect(await _onServer(session), [_edited]);

        await _touch(tester, find.text('Withdraw'));
        // The row's own Withdraw stays in the tree under the question.
        final confirm = find.descendant(
          of: find.byElementPredicate(
            (element) =>
                element.widget is ButtonStyleButton &&
                (ModalRoute.of(element)?.isCurrent ?? false),
          ),
          matching: find.textContaining('Withdraw'),
        );
        await pumpUntilVisible(tester, find.text('Cancel'));
        expect(await _onServer(session), [_edited]);
        await _touch(tester, confirm);
        await pumpUntil(
          tester,
          () => find.textContaining(_edited).evaluate().isEmpty,
          label: 'the withdrawn statement leaves the page',
        );
        expect(await _onServer(session), isEmpty);
      },
    ),
  );

  testWidgets(
    'browser Back over an unsent edit asks, keeps the draft or returns to '
    'Statements with nothing sent',
    (tester) => asStatementAuthor(
      tester,
      runName: 'statement-management-back',
      journey: (seed, session) async {
        // A new statement will do: the server's pause between submissions is
        // checked when an edit is sent, is never told to the client, and
        // nothing is sent here.
        await _write(session, seed.helper.userId);
        await _openWritten(tester);
        await _touch(tester, find.text('Edit'));
        await pumpUntilVisible(tester, _field);
        await tester.enterText(_field, _edited);
        await tester.pump();
        final editing = browserRoute().path;

        for (final discard in [false, true]) {
          await browserBack(tester);
          await pumpSettleBounded(tester);
          expect(_prompt, findsOneWidget);
          final dialog = tester.widget<TenturaConfirmDialog>(_prompt);
          await _touch(
            tester,
            find.descendant(
              of: _prompt,
              matching: find.text(
                discard ? dialog.confirmLabel! : dialog.cancelLabel!,
              ),
            ),
          );
          expect(_prompt, findsNothing);
          expect(browserRoute().path, discard ? _statementsPath : editing);
          if (!discard) {
            expect(
              tester.widget<EditableText>(_field).controller.text,
              _edited,
            );
          }
        }
        expect(_field, findsNothing);
        expect(find.text('Statements'), findsOneWidget);
        expect(find.text(_written), findsOneWidget);
        expect(await _onServer(session), [_written]);
      },
    ),
  );
}
