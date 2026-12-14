import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/inbox/ui/screen/conversations_screen.dart';
import 'package:tentura/features/inbox/ui/widget/post_conversation_row.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser Back keeps a Post draft open on save failure and saves it on retry',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('post-draft-save-retry'),
      );
      await loginAs(tester, fixture.authorEmail);
      await goToPath(tester, kPathConversations);
      final conversations = find.byType(ConversationsScreen);
      await pumpUntilVisible(tester, conversations);
      await pumpUntil(
        tester,
        () => browserRoute().path == kPathConversations,
        label: 'Conversations in the browser address before opening a Post',
      );
      final backTarget = browserRoute();
      unawaited(GetIt.I<AppNavigator>().createPost());

      final screen = find.byType(PostCreateScreen);
      final body = find.byKey(PostCreateScreen.textFieldKey);
      const saved = 'Meet at the library at six.';
      const revised = 'Meet at the library at seven and bring the notes.';
      await pumpUntilVisible(tester, body);
      await tester.enterText(body, saved);
      await tester.pump();
      final bodyContext = tester.element(body);
      final cubit = bodyContext.read<BeaconCreateCubit>();
      // Post surfaces the BeaconSaveFailure wrapper, not its GraphQL cause.
      // Request unwraps the cause and displays its server message instead.
      final saveErrorCopy = L10n.of(bodyContext)!.errorGenericAction;
      await cubit.flushPostDraft().timeout(const Duration(seconds: 15));
      final id = cubit.state.draftId;
      expect(id, isNotNull);
      await pumpUntil(
        tester,
        () => browserRoute().queryParameters[kQueryBeaconDraftId] == id,
        label: 'saved Post draft ID in the browser address',
      );
      final editorUrl = browserRoute();
      expect(editorUrl.path, kPathPostNew);
      expect(cubit.hasUnpersistedEdits, isFalse);

      const mutation = 'PostUpdateDraft';
      const failureText = 'Draft changes could not be saved.';
      final network = BrowserGraphqlTransportProbe()..install();
      addTearDown(network.dispose);
      Iterable<Map<String, dynamic>> writes() => network.entries.where(
        (entry) => entry['operation'] == mutation,
      );
      network.rejectNextOperation(mutation, failureText);
      await tester.enterText(body, revised);
      await tester.pump();
      expect(cubit.hasUnpersistedEdits, isTrue);
      expect(writes(), isEmpty, reason: 'Back must trigger the first save');

      await browserBack(tester);
      await pumpUntil(
        tester,
        () => writes().any((entry) => entry['failed'] == true),
        label: 'Back flushes the revised Post body and the server rejects it',
      );
      final rejected = writes().singleWhere((entry) => entry['failed'] == true);
      expect(rejected['variables'], containsPair('id', id));
      expect(rejected['variables'], containsPair('body', revised));
      final error = find.descendant(
        of: screen,
        matching: find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(saveErrorCopy, findRichText: true),
        ),
      );
      await pumpUntil(
        tester,
        () => error.evaluate().isNotEmpty || screen.evaluate().isEmpty,
        label: 'the composer shows the save failure or Back has left it',
      );
      await pumpSettleBounded(tester);
      final revisedBody = find.descendant(
        of: body,
        matching: find.text(revised),
      );
      expect(
        (
          url: browserRoute(),
          composers: screen.evaluate().length,
          revisedFields: revisedBody.evaluate().length,
          errors: error.hitTestable().evaluate().length,
          unsaved: cubit.hasUnpersistedEdits,
        ),
        (
          url: editorUrl,
          composers: 1,
          revisedFields: 1,
          errors: 1,
          unsaved: true,
        ),
        reason:
            'failed Back must keep the same dirty Post draft and save error',
      );

      // The rejection is one-shot. Retry from the restored history entry,
      // without changing the text or using the in-app Keep action.
      await browserBack(tester);
      await pumpUntil(
        tester,
        () =>
            browserRoute() == backTarget && conversations.evaluate().isNotEmpty,
        label: 'the second Back reaches Conversations',
      );
      expect(screen, findsNothing);
      final retry = writes().singleWhere((entry) => entry['failed'] == false);
      expect(retry['variables'], containsPair('id', id));
      expect(retry['variables'], containsPair('body', revised));
      expect(retry['response'], isNot(contains('errors')));
      expect(
        retry['response'],
        containsPair(
          'data',
          containsPair('postUpdateDraft', containsPair('id', id)),
        ),
      );

      await tapAndSettle(
        tester,
        find.textContaining(RegExp(r'^Drafts\b')).first,
      );
      final draftPreview = find.descendant(
        of: find.byType(PostConversationRow),
        matching: find.text(revised),
      );
      await tapAndSettle(tester, draftPreview);
      await pumpUntilVisible(tester, revisedBody);
      final reopened = tester.element(body).read<BeaconCreateCubit>();
      expect(reopened.state.draftId, id);
      await pumpUntil(
        tester,
        () =>
            browserRoute().path == kPathPostNew &&
            browserRoute().queryParameters[kQueryBeaconDraftId] == id,
        label: 'the reopened Post draft retains the same ID in the address',
      );
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
