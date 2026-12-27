// A browser journey of one disposable author on a phone viewport.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'e2e_test_helpers.dart' show goToPath, launchApp, uniqueRunId;
import 'statement_browser_support.dart';

const _phone = Size(375, 667);

web.Element? _focusedElement() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element;
}

/// Whether the DOM focus is on a text field.
bool browserIsEditing() =>
    const {'textarea', 'input'}.contains(_focusedElement()?.localName);

/// Runs [journey] as a disposable author at [path], if any, of the
/// seeded pair, and withdraws what the author wrote. The pair is new unless
/// [emails] name one.
Future<void> asStatementAuthor(
  WidgetTester tester, {
  required String runName,
  required Future<void> Function(
    StatementSeed seed,
    StatementSessionCase session,
  )
  journey,
  String Function(StatementSeed seed)? path,
  ({String author, String helper})? emails,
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
    final seed = await support.seed(
      runId: uniqueRunId(runName),
      authorEmail: emails?.author,
      helperEmail: emails?.helper,
    );
    await support.switchTo(seed.author);
    await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
    final session = GetIt.I<StatementSessionCase>();
    try {
      if (path != null) await goToPath(tester, path(seed));
      await journey(seed, session);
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
