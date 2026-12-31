import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_statements_sliver.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/features/statement/ui/widget/statement_review_steps.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';
import 'support/statement_browser_support.dart';
import 'support/statement_subject_journey.dart' show touch;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final ru in [true, false]) {
    for (final size in [const Size(375, 667), const Size(1280, 900)]) {
      testWidgets('Author cards, two answers and attribution: ru=$ru $size', (
        t,
      ) async {
        final client = http.Client();
        addTearDown(client.close);
        final s = StatementBrowserSupport(
          client: client,
          pageOrigin: Uri.base,
          serverName: kServerName,
          qaToken: const String.fromEnvironment('QA_AUTH_TOKEN'),
        );
        await launchApp(app.main);
        await resizeViewport(t, size);
        await s.signOut();
        await s.withCleanup(() async {
          final seed = await s.seed(runId: uniqueRunId('cards'));
          const author = 'Vera Weaver';
          final reader = (await s.seed(
            runId: uniqueRunId('reader'),
            helperEmail: seed.helper.email,
          )).author;
          await s.seed(
            runId: uniqueRunId('mutual'),
            authorEmail: seed.author.email,
            helperEmail: reader.email,
          );
          await s.nameActor(seed.author, author);
          final session = GetIt.I<StatementSessionCase>();
          Future<void> login(StatementActor actor) async {
            await s.switchTo(actor);
            await GetIt.I<SettingsCubit>().setLocalePreference(
              ru ? kLocalePreferenceRu : kLocalePreferenceEn,
            );
            await session.refreshReviews();
            await pumpSettleBounded(t);
          }

          Future<void> profile() =>
              goToPath(t, '$kPathProfileView/${seed.helper.userId}');
          Finder label(String text) => find.text(text, skipOffstage: false);
          final write = find.textContaining(
            ru ? 'Написать о человеке:' : 'Write about ',
            skipOffstage: false,
          );
          final edit = label(ru ? 'Изменить' : 'Edit');
          Future<void> send(Finder entry, String words) async {
            await touch(t, entry);
            final field = find.byType(TextFormField).last;
            await pumpUntilVisible(t, field);
            await t.enterText(field, words);
            await t.pump();
            await touch(
              t,
              find.text(ru ? 'Отправить на одобрение' : 'Send for approval'),
            );
            await pumpUntilVisible(t, label(words));
          }

          await login(seed.author);
          await profile();
          const first = 'Fixed my bicycle.';
          const edited = 'Repaired my bicycle wheel.';
          const second = 'Helped me pack boxes.';
          await send(write, first);
          await send(edit, edited);
          expect(label(first), findsNothing);
          await send(write, second);
          expect(
            label(ru ? 'На рассмотрении' : 'Pending review'),
            findsNWidgets(2),
          );
          await goToPath(t, kPathNetwork);
          await pumpUntilVisible(
            t,
            find.byIcon(Icons.pending_actions_outlined),
          );
          await login(seed.helper);
          await goToPath(t, kPathInbox);
          final review = find.text(ru ? 'Проверить' : 'Review');
          for (final remaining in [1, 0]) {
            await touch(t, review.first);
            await pumpUntilVisible(t, find.text(ru ? 'Одобрить' : 'Approve'));
            final steps = t.widget<StatementReviewSteps>(
              find.byType(StatementReviewSteps),
            );
            final approve = steps.review.text == edited;
            if (!approve) expect(steps.review.text, second);
            await touch(
              t,
              find.text(
                approve
                    ? (ru ? 'Одобрить' : 'Approve')
                    : (ru ? 'Отклонить' : 'Decline'),
              ),
            );
            await pumpUntil(
              t,
              () => review.evaluate().length == remaining,
              label: 'review completed',
            );
          }
          await login(seed.author);
          await goToPath(t, kPathInbox);
          final response = find.text(ru ? 'Посмотреть ответ' : 'View response');
          await pumpUntil(
            t,
            () => response.evaluate().length == 2,
            label: 'two private answers',
          );
          await profile();
          await pumpUntilVisible(t, label(ru ? 'Одобрено' : 'Approved'));
          expect(label(ru ? 'Отклонено' : 'Declined'), findsOneWidget);
          expect(edit, findsOneWidget);
          expect(label(edited), findsOneWidget);
          await login(reader);
          await profile();
          final attribution = find.descendant(
            of: find.byType(ProfileStatementsSliver, skipOffstage: false),
            matching: label(author),
            skipOffstage: false,
          );
          await pumpUntilVisible(t, attribution);
          await t.ensureVisible(attribution.first);
          await pumpSettleBounded(t);
          expect(attribution.hitTestable(), findsOneWidget);
          expect(label(edited), findsOneWidget);
          expect(label(second), findsNothing);
          await login(seed.author);
          await session.refreshOwnStatements();
          for (final row in session.ownStatements) {
            await session.withdraw(statementId: row.statementId);
          }
          expect(t.takeException(), isNull);
        });
      });
    }
  }
}
