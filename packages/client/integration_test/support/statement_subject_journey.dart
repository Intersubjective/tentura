// A browser journey of the person a statement is about, on a phone viewport,
// with that statement waiting for their review.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'e2e_test_helpers.dart'
    show goToPath, launchApp, pumpSettleBounded, pumpUntilVisible, uniqueRunId;
import 'statement_browser_support.dart';

const _phone = Size(375, 667);

/// Runs [journey] with a review of [words] waiting for the helper.
Future<void> withPendingReview(
  WidgetTester tester, {
  required String runName,
  required String words,
  required Future<void> Function(
    StatementBrowserSupport support,
    StatementSeed seed,
    String revisionId,
  )
  journey,
  String locale = kLocalePreferenceEn,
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
        statements: [
          SeedStatement(
            by: StatementSeedRole.author,
            about: StatementSeedRole.helper,
            text: words,
            pending: true,
          ),
        ],
      );
      await support.switchTo(seed.helper);
      await GetIt.I<SettingsCubit>().setLocalePreference(locale);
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

/// Open Activity after the account change has rebuilt the authenticated shell.
/// [StatementBrowserSupport.switchTo] waits for AuthCubit, not the router:
/// the login redirect to Profile can otherwise replace the new navigation.
Future<void> openAuthorActivity(
  WidgetTester tester,
  StatementBrowserSupport support,
  StatementSeed seed,
) async {
  await support.switchTo(seed.author);
  await pumpSettleBounded(tester);
  await goToPath(tester, kPathInbox);
}

/// Scrolls [target] into view and taps it with a touch pointer.
Future<void> touch(WidgetTester tester, Finder target) async {
  await pumpUntilVisible(tester, target);
  await tester.ensureVisible(target);
  await pumpSettleBounded(tester);
  await tester.tap(target); // A touch pointer by default.
  await pumpSettleBounded(tester);
}
