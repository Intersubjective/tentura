// Statement journeys of two actors over the shared browser support: what one
// reads stays theirs, and a profile survives a logout round trip.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart' show AuthCubit;
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart'
    show goToPath, launchApp, pumpSettleBounded, pumpUntilVisible, uniqueRunId;
import 'support/statement_browser_support.dart';

const _phone = Size(375, 667);
const _byAuthor = 'They restored the backups with me.';
const _byHelper = 'They explained the migration to me.';

// Profile discovery excludes the writer and the subject. Both readers write
// about the same third person and must see only each other's statement there.
Future<({StatementActor author, StatementActor helper, String profileId})>
_seed(StatementBrowserSupport support, String runId) async {
  final pair = await support.seed(runId: runId);

  Future<StatementSeed> write(
    StatementActor writer,
    String text, {
    String? about,
  }) => support.seed(
    runId: uniqueRunId('statement-profile'),
    authorEmail: writer.email,
    helperEmail: about,
    statements: [
      SeedStatement(
        by: StatementSeedRole.author,
        about: StatementSeedRole.helper,
        text: text,
      ),
    ],
  );
  final subject = (await write(pair.author, _byAuthor)).helper;
  await write(pair.helper, _byHelper, about: subject.email);
  return (author: pair.author, helper: pair.helper, profileId: subject.userId);
}

/// Starts the app on a phone viewport with nobody signed in.
Future<StatementBrowserSupport> _start(WidgetTester tester) async {
  await launchApp(app.main);
  await resizeViewport(tester, _phone);
  final support = StatementBrowserSupport(
    client: http.Client(),
    pageOrigin: Uri.base,
    serverName: kServerName,
    qaToken: const String.fromEnvironment('QA_AUTH_TOKEN'),
  );
  await support.signOut();
  return support;
}

/// Opens the profile of [userId] and brings [statement] into view.
Future<void> _openProfile(
  WidgetTester tester,
  String userId,
  String statement,
) async {
  // Let the login redirect finish before navigating, including on re-entry.
  await pumpSettleBounded(tester);
  await goToPath(tester, '$kPathProfileView/$userId');
  final words = find.text(statement, skipOffstage: false);
  await pumpUntilVisible(tester, words);
  await tester.ensureVisible(words);
  await tester.pump();
}

/// Leaves the open profile before the account changes under it.
Future<void> _leaveProfile(WidgetTester tester) async {
  await GetIt.I<RootRouter>().replaceAll([const AuthLoginRoute()]);
  await tester.pump(const Duration(milliseconds: 150));
}

List<String> _ownTexts() => [
  for (final own in GetIt.I<StatementSessionCase>().ownStatements) own.text,
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a second actor gets nothing the first one had read', (
    tester,
  ) async {
    final support = await _start(tester);
    await support.withCleanup(() async {
      final seed = await _seed(support, uniqueRunId('statement-isolation'));

      await support.switchTo(seed.author);
      await GetIt.I<StatementSessionCase>().refreshOwnStatements();
      expect(_ownTexts(), [_byAuthor]);
      await _openProfile(tester, seed.profileId, _byHelper);
      expect(find.text(_byHelper), findsOneWidget);
      expect(find.text(_byAuthor, skipOffstage: false), findsNothing);

      await _leaveProfile(tester);
      await support.switchTo(seed.helper);
      expect(_ownTexts(), isEmpty);
      await GetIt.I<StatementSessionCase>().refreshOwnStatements();
      expect(_ownTexts(), [_byHelper]);
      await _openProfile(tester, seed.profileId, _byAuthor);
      expect(find.text(_byAuthor), findsOneWidget);
      expect(find.text(_byHelper, skipOffstage: false), findsNothing);

      await _leaveProfile(tester);
      await support.switchTo(seed.author);
      expect(_ownTexts(), isEmpty);
      await _openProfile(tester, seed.profileId, _byHelper);
      expect(find.text(_byHelper), findsOneWidget);
      expect(find.text(_byAuthor, skipOffstage: false), findsNothing);
      await _leaveProfile(tester);
    });
  });

  testWidgets('a profile is read, gone after logout, and read again', (
    tester,
  ) async {
    final support = await _start(tester);
    await support.withCleanup(() async {
      final seed = await _seed(support, uniqueRunId('statement-round-trip'));

      await support.switchTo(seed.author);
      await GetIt.I<StatementSessionCase>().refreshOwnStatements();
      await _openProfile(tester, seed.profileId, _byHelper);
      expect(find.text(_byHelper), findsOneWidget);
      expect(find.text(_byAuthor, skipOffstage: false), findsNothing);

      await _leaveProfile(tester);
      await support.signOut();
      await tester.pump();
      expect(GetIt.I<AuthCubit>().state.currentAccountId, isEmpty);
      expect(_ownTexts(), isEmpty);
      expect(GetIt.I<StatementSessionCase>().reviews, isEmpty);
      expect(find.text(_byHelper, skipOffstage: false), findsNothing);

      await support.switchTo(seed.author);
      await _openProfile(tester, seed.profileId, _byHelper);
      expect(find.text(_byHelper), findsOneWidget);
      await _leaveProfile(tester);
    });
  });
}
