// An accepted invitation in a real browser on a phone: the question about the
// newcomer by touch, the DOM focus in the composer, browser Back over an
// untouched composer, and the server's record of the one statement sent.
//
// Both accounts are disposable QA accounts of the local stack. The invitee
// signs up with the invitation code directly, so no mail is sent.

import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/invitation/data/gql/_g/invitation_create.req.gql.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/main.dart' as app;

import 'support/browser_graphql_transport_probe.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';
import 'support/statement_author_journey.dart' show browserIsEditing;
import 'support/statement_browser_support.dart' show resizeViewport;
import 'support/statement_subject_journey.dart' show touch;

const _phone = Size(375, 667);
const _name = 'Dina Newcomer';
const _words = 'Dina translated our whole meeting for us.';

/// The changes that settle the question or speak about the newcomer, as far as
/// the app has sent them to the server.
List<String> _sentChanges(BrowserGraphqlTransportProbe transport) => [
  for (final entry in transport.entries)
    if ((entry['query'] as String).trimLeft().startsWith('mutation'))
      for (final field in [
        'inviteSeedPromptSkip',
        'inviteSeedPromptAnswer',
        'statementSubmit',
        'contactSet',
      ])
        if (RegExp('\\b$field\\b').hasMatch(entry['query'] as String)) field,
];

/// The name the newcomer gives themselves.
Future<void> _nameSignedInAccount(String displayName) async {
  final response = await web.window
      .fetch(
        Uri.base.resolve('/api/v2/accounts/me/profile').toString().toJS,
        web.RequestInit(
          method: 'PATCH',
          credentials: 'include',
          headers: web.Headers()..set('Content-Type', 'application/json'),
          body: jsonEncode({'displayName': displayName}).toJS,
        ),
      )
      .toDart;
  expect(response.status, 200);
}

/// Creates an account with the invitation [code] and signs it in.
Future<void> _signUpWithCode(String email, String code) async {
  final response = await web.window
      .fetch(
        Uri.base.resolve('/api/v2/auth/email/test-login').toString().toJS,
        web.RequestInit(
          method: 'POST',
          credentials: 'include',
          headers: web.Headers()..set('Content-Type', 'application/json'),
          body: jsonEncode({'email': email, 'inviteCode': code}).toJS,
        ),
      )
      .toDart;
  final text = (await response.text().toDart).toDart;
  expect(response.status, 200, reason: text);
  expect((jsonDecode(text) as Map)['isNewAccount'], isTrue);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'touch leads from the question to a focused composer, browser Back sends '
    'nothing, and one statement about the newcomer is stored',
    (tester) async {
      await launchApp(app.main);
      await resizeViewport(tester, _phone);
      final semantics = tester.ensureSemantics();
      try {
        final runId = uniqueRunId('statement-invitation');
        final fixture = await bootstrapFixture(runId: runId);
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        final created = await postGraphQlAsUser(
          email: fixture.authorEmail,
          restoreEmail: fixture.authorEmail,
          // The addressee name becomes the inviter's private name for them.
          request: GInvitationCreateReq((b) => b.vars..addresseeName = _name),
        );
        final code =
            ((created['data'] as Map)['invitationCreate'] as Map)['id']
                as String;
        await logout(tester);

        await _signUpWithCode('it-newcomer-$runId@test.tentura.local', code);
        await _nameSignedInAccount(_name);
        await GetIt.I<AuthCase>().tryBootstrapSession();
        await pumpUntil(
          tester,
          () => GetIt.I<AuthCubit>().state.currentAccountId.isNotEmpty,
          label: 'the newcomer is signed in',
        );
        final newcomerId = GetIt.I<AuthCubit>().state.currentAccountId;
        await logout(tester);

        await loginAs(tester, fixture.authorEmail);
        await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
        final session = GetIt.I<StatementSessionCase>();
        final transport = BrowserGraphqlTransportProbe()..install();
        try {
          await goToPath(tester, kPathInbox);
          final question = find.widgetWithText(
            FilledButton,
            'What can $_name help with?',
          );
          final write = find.text('Write about $_name');
          final send = find.text('Send for approval');
          await pumpUntil(
            tester,
            () => question.evaluate().isNotEmpty,
            timeout: const Duration(seconds: 60),
            label: 'the question about the newcomer',
          );

          Future<void> openComposer() async {
            await touch(tester, write);
            await pumpUntilVisible(tester, send);
            await pumpUntil(
              tester,
              browserIsEditing,
              label: 'DOM focus in the composer',
            );
          }

          await touch(tester, question);
          await pumpUntilVisible(tester, write);
          await openComposer();

          await browserBack(tester);
          await pumpSettleBounded(tester);
          // Long enough for a change started by leaving to reach the network.
          await pumpBounded(tester, frames: 30);
          expect(send, findsNothing);
          expect(_sentChanges(transport), isEmpty);
          expect(browserRoute().path, kPathInbox);
          await session.refreshOwnStatements();
          expect(session.ownStatements, isEmpty);

          // Back may have returned to the setup sheet or to Activity.
          if (write.hitTestable().evaluate().isEmpty) {
            await touch(tester, question);
          }
          await openComposer();
          final field = find
              .byType(EditableText)
              .hitTestable(); // The composer is on top.
          await tester.enterText(field.last, _words);
          await tester.pump();
          await touch(tester, send);
          await pumpUntil(
            tester,
            () => send.evaluate().isEmpty && write.evaluate().isEmpty,
            label: 'the composer and the setup sheet close',
          );
          await pumpUntil(
            tester,
            () => question.evaluate().isEmpty,
            label: 'the question is gone',
          );
          expect(browserRoute().path, kPathInbox);

          // The record is of the real traffic: it holds what was just sent.
          expect(_sentChanges(transport), [
            'statementSubmit',
            'inviteSeedPromptAnswer',
          ]);

          await session.refreshOwnStatements();
          final own = session.ownStatements.single;
          expect(own.subjectId, newcomerId);
          expect(own.text, _words);
          expect(own.requestId, isNull);
        } finally {
          transport.dispose();
          await session.refreshOwnStatements();
          for (final own in session.ownStatements) {
            await session.withdraw(statementId: own.statementId);
          }
        }
      } finally {
        await logout(tester);
        semantics.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
