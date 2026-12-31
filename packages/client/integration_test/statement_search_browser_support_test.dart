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
import 'package:tentura/features/statement/data/gql/_g/statement_decide.req.gql.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart'
    show goToPath, launchApp, pumpSettleBounded, pumpUntilVisible, uniqueRunId;
import 'support/statement_browser_support.dart';

const _phone = Size(375, 667);
const _byAuthor = 'They restored the backups with me.';
const _byHelper = 'They explained the migration to me.';

// Both authors can see the same published statements on the third person's
// profile. Their private author lists must still be isolated on account switch.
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

  testWidgets('switching accounts isolates private lists', (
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
      expect(find.text(_byAuthor, skipOffstage: false), findsOneWidget);

      await _leaveProfile(tester);
      await support.switchTo(seed.helper);
      expect(_ownTexts(), isEmpty);
      await pumpSettleBounded(tester);
      expect(find.text(_byAuthor, skipOffstage: false), findsNothing);
      expect(find.text(_byHelper, skipOffstage: false), findsNothing);
      await GetIt.I<StatementSessionCase>().refreshOwnStatements();
      expect(_ownTexts(), [_byHelper]);
      await _openProfile(tester, seed.profileId, _byAuthor);
      expect(find.text(_byAuthor), findsOneWidget);
      expect(find.text(_byHelper, skipOffstage: false), findsOneWidget);

      await _leaveProfile(tester);
      await support.switchTo(seed.author);
      expect(_ownTexts(), isEmpty);
      await pumpSettleBounded(tester);
      expect(find.text(_byAuthor, skipOffstage: false), findsNothing);
      expect(find.text(_byHelper, skipOffstage: false), findsNothing);
      await _openProfile(tester, seed.profileId, _byHelper);
      expect(find.text(_byHelper), findsOneWidget);
      expect(find.text(_byAuthor, skipOffstage: false), findsOneWidget);
      await _leaveProfile(tester);
    });
  });

  testWidgets(
    'approval reaches the open profile and survives logout and re-entry',
    (tester) async {
      final support = await _start(tester);
      await support.withCleanup(() async {
        final seed = await support.seed(
          runId: uniqueRunId('statement-round-trip'),
          statements: const [
            SeedStatement(
              by: StatementSeedRole.author,
              about: StatementSeedRole.helper,
              text: _byAuthor,
              pending: true,
            ),
          ],
        );

        await support.switchTo(seed.author);
        final session = GetIt.I<StatementSessionCase>();
        await session.refreshOwnStatements();
        final revision = session.ownStatements.single.revisionId;
        await pumpSettleBounded(tester);
        await goToPath(tester, '$kPathProfileView/${seed.helper.userId}');
        final entry = find.textContaining('Write about', skipOffstage: false);
        await pumpUntilVisible(tester, entry);
        await tester.ensureVisible(entry);
        await pumpSettleBounded(tester);
        final words = find.text(_byAuthor, skipOffstage: false);
        expect(words, findsNothing);
        await support.actAs(
          seed.helper,
          GStatementDecideReq(
            (b) => b.vars
              ..revisionId = revision
              ..decision = 'approved',
          ),
          restore: seed.author,
        );
        // The author has not left or refreshed the profile.
        await pumpUntilVisible(tester, words);
        await tester.ensureVisible(words);
        await tester.pump();
        expect(find.text(_byAuthor), findsOneWidget);

        await _leaveProfile(tester);
        await support.signOut();
        await tester.pump();
        expect(GetIt.I<AuthCubit>().state.currentAccountId, isEmpty);
        expect(_ownTexts(), isEmpty);
        expect(GetIt.I<StatementSessionCase>().reviews, isEmpty);
        expect(find.text(_byAuthor, skipOffstage: false), findsNothing);

        await support.switchTo(seed.author);
        await _openProfile(tester, seed.helper.userId, _byAuthor);
        expect(find.text(_byAuthor), findsOneWidget);
        await _leaveProfile(tester);
      });
    },
  );
}
