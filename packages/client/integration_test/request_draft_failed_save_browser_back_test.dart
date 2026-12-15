import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser Back keeps a Request draft open on save failure and saves it on retry',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('draft-save-retry'),
      );
      await loginAs(tester, fixture.authorEmail);
      await goToPath(tester, kPathMyWork);
      await pumpUntilVisible(tester, find.byType(MyWorkScreen));
      await pumpSettleBounded(tester);
      final backTarget = browserRoute();
      expect(backTarget.path, kPathMyWork);
      unawaited(GetIt.I<AppNavigator>().createBeacon());

      final screen = find.byType(BeaconCreateScreen);
      final titleField = find.byKey(TestIds.key(TestIds.requestTitle));
      final bodyField = find.byKey(TestIds.key(TestIds.requestDescription));
      final title = uniqueRequestTitle('Help on the stairs');
      const saved = 'Please bring a trolley for the stairs.';
      const revised = 'Please bring two trolleys and a blanket for the stairs.';
      await pumpUntilVisible(tester, titleField);
      await tester.enterText(titleField, title);
      await tester.enterText(bodyField, saved);
      await tester.pump();
      final cubit = tester.element(bodyField).read<BeaconCreateCubit>();
      await cubit.flushAutosave().timeout(const Duration(seconds: 15));
      final id = cubit.state.draftId;
      expect(id, isNotNull);
      await pumpUntil(
        tester,
        () => browserRoute().queryParameters[kQueryBeaconDraftId] == id,
        label: 'saved draft ID in the browser address',
      );
      final editorUrl = browserRoute();
      expect(editorUrl.path, kPathBeaconNew);
      expect(cubit.hasUnpersistedEdits, isFalse);

      const mutation = 'BeaconUpdateDraft';
      const failureText = 'Draft changes could not be saved.';
      final network = BrowserGraphqlTransportProbe()..install();
      addTearDown(network.dispose);
      Iterable<Map<String, dynamic>> writes() => network.entries.where(
        (entry) => entry['operation'] == mutation,
      );
      network.rejectNextOperation(mutation, failureText);
      await tester.enterText(bodyField, revised);
      await tester.pump();
      expect(cubit.hasUnpersistedEdits, isTrue);
      expect(writes(), isEmpty, reason: 'Back must trigger the first save');

      await browserBack(tester);
      await pumpUntil(
        tester,
        () => writes().any((entry) => entry['failed'] == true),
        label: 'Back flushes the revised description and the server rejects it',
      );
      final rejected = writes().singleWhere((entry) => entry['failed'] == true);
      expect(rejected['variables'], containsPair('id', id));
      expect(rejected['variables'], containsPair('description', revised));
      final error = find.descendant(
        of: screen,
        matching: find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(failureText, findRichText: true),
        ),
      );
      // Wait until the failed write has a visible outcome. The broken path
      // can replace the editor before the snackbar finishes animating in.
      await pumpUntil(
        tester,
        () => error.evaluate().isNotEmpty || screen.evaluate().isEmpty,
        label: 'the editor shows the failure or Back has left it',
      );
      await pumpSettleBounded(tester);
      final revisedBody = find.descendant(
        of: bodyField,
        matching: find.text(revised),
      );
      expect(
        (
          url: browserRoute(),
          titleFields: titleField.evaluate().length,
          bodyFields: revisedBody.evaluate().length,
          errors: error.hitTestable().evaluate().length,
          unsaved: cubit.hasUnpersistedEdits,
        ),
        (
          url: editorUrl,
          titleFields: 1,
          bodyFields: 1,
          errors: 1,
          unsaved: true,
        ),
        reason:
            'failed Back must keep the same editor, revised text and save error visible',
      );

      // The one-shot rejection has been consumed. Try the same browser action
      // again, without typing anything else or selecting an in-app save action.
      expect(writes(), [
        rejected,
      ], reason: 'no save retried before second Back');
      await browserBack(tester);
      await pumpUntil(
        tester,
        () =>
            browserRoute() == backTarget &&
            find.byType(MyWorkScreen).evaluate().isNotEmpty,
        label: 'the second Back reaches My Work',
      );
      expect(screen, findsNothing);
      final attempts = writes().toList();
      expect(attempts, hasLength(2));
      final retry = attempts.last;
      expect(
        retry,
        containsPair('completed', true),
        reason: 'Back waits for the save',
      );
      expect(retry, containsPair('failed', false));
      expect(retry['variables'], containsPair('id', id));
      expect(retry['variables'], containsPair('description', revised));
      expect(retry['response'], isNot(contains('errors')));
      expect(
        retry['response'],
        containsPair(
          'data',
          containsPair('beaconUpdateDraft', containsPair('id', id)),
        ),
      );
      final drafts = find.textContaining(RegExp(r'^Drafts\b'));
      await pumpUntilVisible(tester, drafts);
      await tapAndSettle(tester, drafts.first);
      await pumpUntilVisible(tester, find.text(title));
      await tapAndSettle(tester, find.text(title));
      await pumpUntilVisible(tester, bodyField);
      expect(revisedBody, findsOneWidget);
      final reopened = tester.element(bodyField).read<BeaconCreateCubit>();
      expect(reopened.state.draftId, id);
      await pumpUntil(
        tester,
        () => browserRoute().queryParameters[kQueryBeaconDraftId] == id,
        label: 'the reopened draft retains the same ID in the address',
      );
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
