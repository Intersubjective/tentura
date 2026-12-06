@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/widget/pending_invites_empty_state.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/person_sheet_test_harness.dart';
import 'people_without_accounts_test.dart' show withEmptyPendingInvitations;

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required Locale locale,
    required VoidCallback onCreateInvitation,
  }) => tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: Scaffold(
        // #661 review: the widget reads L10n from its context.
        body: PendingInvitesEmptyState(onCreateInvitation: onCreateInvitation),
      ),
    ),
  );

  testWidgets(
    'empty Pending list does not talk about a link that is not shown',
    (
      tester,
    ) async {
      final en = lookupL10n(const Locale('en'));
      await pump(tester, locale: const Locale('en'), onCreateInvitation: () {});

      expect(find.text(en.invitationDualPurposeBody), findsNothing);
      expect(find.text(en.friendsInvitesEmptyTitle), findsNothing);
      expect(find.textContaining('link'), findsNothing);
    },
  );

  group('Pending invitations offer Add person', () {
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
        'the $language empty state explains where sent invites appear',
        (
          tester,
        ) async {
          final locale = Locale(language);
          final l10n = lookupL10n(locale);
          await pump(tester, locale: locale, onCreateInvitation: () {});

          expect(find.text(title), findsOneWidget);
          expect(find.text(l10n.invitationDualPurposeBody), findsNothing);
          expect(
            find.textContaining(RegExp('link|ссылка', caseSensitive: false)),
            findsNothing,
          );
          expect(find.text('Create invitation'), findsNothing);
          expect(find.text(action).hitTestable(), findsOneWidget);
          expect(find.textContaining(sentHere), findsOneWidget);
          expect(find.text(oldBody), findsNothing);
        },
      );
    }

    testWidgets(
      'Add person opens the name sheet without creating an invitation',
      (
        tester,
      ) async {
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        await withEmptyPendingInvitations(
          tester,
          locale: locale,
          exercise: (empty, sent) async {
            final button = find
                .descendant(
                  of: empty,
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget is ButtonStyleButton && widget.onPressed != null,
                  ),
                )
                .hitTestable();
            expect(button, findsOneWidget);
            final label = find.descendant(
              of: button,
              matching: find.text('Add person'),
            );
            final addLabels = label.evaluate().length;
            expect(
              find.widgetWithText(TextField, l10n.personCreateName),
              findsNothing,
            );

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
              addLabels,
              1,
              reason: 'The button that opens the sheet is labelled Add person.',
            );
          },
        );
      },
    );
  });
}
