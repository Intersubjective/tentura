@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/person_sheet_test_harness.dart';
import 'people_without_accounts_test.dart' show withEmptyPendingInvitations;

void main() {
  group('Friends invitation empty states', () {
    for (final (language, title, action, oldBody, sentHere) in [
      (
        'en',
        'No pending invitations',
        'Add person',
        'Create an invitation to bring in someone you trust.',
        RegExp(
          '^(?=.*invit(?:e|ation)s?)(?=.*(?:you send|you.ve sent|sent by you))(?=.*here).+',
          caseSensitive: false,
        ),
      ),
      (
        'ru',
        'Нет ожидающих приглашений',
        'Добавить человека',
        'Создайте приглашение, чтобы позвать человека, которому вы доверяете.',
        RegExp(
          '^(?=.*приглашени)(?=.*(?:вы отправ|отправленные вами|ваши отправленные))(?=.*здесь).+',
          caseSensitive: false,
        ),
      ),
    ]) {
      testWidgets(
        'Pending explains sent invites and Add person opens the name sheet ($language)',
        (
          tester,
        ) async {
          final locale = Locale(language);
          final l10n = lookupL10n(locale);
          await withEmptyPendingInvitations(
            tester,
            locale: locale,
            exercise: (empty, sent) async {
              final heading = find.text(title);
              final list = find.ancestor(
                of: heading,
                matching: find.byType(CustomScrollView),
              );
              expect(heading, findsOneWidget);
              expect(find.text(l10n.invitationDualPurposeBody), findsNothing);
              expect(find.text('No invitations yet'), findsNothing);
              expect(
                find.descendant(
                  of: list,
                  matching: find.textContaining(
                    RegExp('link|ссылка', caseSensitive: false),
                  ),
                ),
                findsNothing,
              );
              expect(find.text('Create invitation'), findsNothing);
              expect(find.textContaining(sentHere), findsOneWidget);
              expect(find.text(oldBody), findsNothing);
              final button = find
                  .widgetWithText(FilledButton, action)
                  .hitTestable();
              expect(button, findsOneWidget);
              expect(
                find.widgetWithText(TextField, l10n.personCreateName),
                findsNothing,
              );
              final sharedAction = find.descendant(
                of: empty,
                matching: find.byKey(TenturaEmptyState.actionKey),
              );
              final sharedStates = empty.evaluate().length;
              final sharedActionCount = sharedAction.evaluate().length;
              final iconCount = find
                  .descendant(
                    of: sharedAction,
                    matching: find.byIcon(Icons.person_add_alt_1),
                  )
                  .evaluate()
                  .length;

              await tester.tap(button);
              await settlePersonSheet(tester);

              expect(
                sent.map((call) => call.operationName),
                isNot(contains('InvitationCreate')),
              );
              expect(find.byType(ShareCodeDialog), findsNothing);
              expect(find.text(l10n.personCreateTitle), findsOneWidget);
              expect(
                find.widgetWithText(TextField, l10n.personCreateName),
                findsOneWidget,
              );
              expect(
                sharedStates,
                1,
                reason: 'Pending uses the shared empty state.',
              );
              expect(
                sharedActionCount,
                1,
                reason: 'Pending uses the shared primary action.',
              );
              expect(
                iconCount,
                1,
                reason: 'Add person includes the person-add glyph.',
              );
            },
          );
        },
      );
    }

    testWidgets('Accepted explains the empty list and goes back to Pending', (
      tester,
    ) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await withEmptyPendingInvitations(
        tester,
        locale: locale,
        exercise: (empty, _) async {
          await tester.tap(find.text(l10n.friendsInvitesSegmentAccepted));
          await tester.pumpAndSettle();
          expect(
            find.text(l10n.friendsInvitesAcceptedEmptyTitle),
            findsOneWidget,
          );
          expect(
            find.text(l10n.friendsInvitesAcceptedEmptyBody),
            findsOneWidget,
          );
          final action = find.widgetWithText(
            TenturaTextAction,
            l10n.friendsInvitesAcceptedEmptyBackToPending,
          );
          expect(action, findsOneWidget);
          final sharedStates = empty.evaluate().length;
          final sharedActions = find
              .descendant(of: empty, matching: action)
              .evaluate()
              .length;

          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(
            find.text(l10n.friendsInvitesPendingEmptyTitle),
            findsOneWidget,
          );
          expect(
            find.text(l10n.friendsInvitesAcceptedEmptyTitle),
            findsNothing,
          );
          expect(
            sharedStates,
            1,
            reason: 'Accepted uses the shared empty state.',
          );
          expect(
            sharedActions,
            1,
            reason: 'Accepted uses the shared secondary action.',
          );
        },
      );
    });
  });
}
