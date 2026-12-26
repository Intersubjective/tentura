// Writing statements in a real browser: the text field's DOM focus, the
// keyboard, browser Back over an unsent text, touch, and the server's record
// of what was sent.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart'
    show
        goToPath,
        launchApp,
        pumpSettleBounded,
        pumpUntil,
        pumpUntilVisible,
        tapAndSettle,
        uniqueRunId;
import 'support/statement_browser_support.dart';

const _phone = Size(375, 667);
const _aboutHelper = 'They restored the backups with me.';
const _aboutMe = 'I repair bicycles on Sundays.';

final _field = find.byType(EditableText);
final _prompt = find.byType(TenturaConfirmDialog);

web.Element? _focusedElement() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element;
}

bool _browserIsEditing() =>
    const {'textarea', 'input'}.contains(_focusedElement()?.localName);

String _draft(WidgetTester tester) =>
    tester.widget<EditableText>(_field).controller.text;

/// Runs [journey] as a disposable author at [path] of the seeded pair, and
/// withdraws what the author wrote.
Future<void> _asAuthor(
  WidgetTester tester, {
  required String runName,
  required String Function(StatementSeed seed) path,
  required Future<void> Function(StatementSessionCase session) journey,
}) async {
  await launchApp(app.main);
  await resizeViewport(tester, _phone);
  final support = StatementBrowserSupport(
    client: http.Client(),
    pageOrigin: Uri.base,
    serverName: kServerName,
    qaToken: const String.fromEnvironment('QA_AUTH_TOKEN'),
  );
  await support.signOut();
  await support.withCleanup(() async {
    final seed = await support.seed(runId: uniqueRunId(runName));
    await support.switchTo(seed.author);
    await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
    final session = GetIt.I<StatementSessionCase>();
    try {
      await goToPath(tester, path(seed));
      await journey(session);
    } finally {
      await session.refreshOwnStatements();
      for (final own in session.ownStatements) {
        await session.withdraw(statementId: own.statementId);
      }
      await GetIt.I<RootRouter>().replaceAll([const AuthLoginRoute()]);
      await tester.pump(const Duration(milliseconds: 150));
    }
  });
}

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
  await pumpUntil(tester, _browserIsEditing, label: 'DOM focus on the text');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a statement about another person is written with the keyboard, survives '
    'browser Back and is submitted once',
    (tester) => _asAuthor(
      tester,
      runName: 'statement-composer-named',
      path: (seed) => '$kPathProfileView/${seed.helper.userId}',
      journey: (session) async {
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
          expect(_browserIsEditing(), isFalse);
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
    (tester) => _asAuthor(
      tester,
      runName: 'statement-composer-self',
      path: (_) => kPathProfile,
      journey: (session) async {
        Future<void> touch(Finder target) async {
          await tester.ensureVisible(target);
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
