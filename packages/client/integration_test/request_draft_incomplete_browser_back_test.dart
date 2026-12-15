import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/app/router/root_router.dart' show RootRouter;
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser Back keeps an incomplete Request until the author discards it',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('incomplete-request-history'),
      );
      await loginAs(tester, fixture.authorEmail);
      await goToPath(tester, kPathMyWork);
      final work = find.byType(MyWorkScreen);
      await pumpUntilVisible(tester, work);
      await pumpSettleBounded(tester);
      final backTarget = browserRoute();
      expect(backTarget.path, kPathMyWork);

      unawaited(GetIt.I<AppNavigator>().createBeacon());
      final editor = find.byType(BeaconCreateScreen);
      final titleField = find.byKey(TestIds.key(TestIds.requestTitle));
      final title = uniqueRequestTitle('Help on the stairs');
      await pumpUntilVisible(tester, titleField);
      await pumpUntil(
        tester,
        () =>
            browserRoute().path == kPathBeaconNew &&
            (browserRoute().queryParameters[kQueryBeaconDraftId] ?? '').isEmpty,
        label: 'new Request editor in the browser address without a draft ID',
      );
      final editorUrl = browserRoute();
      final router = GetIt.I<RootRouter>();
      final editorRoute = router.currentUrl;
      await tester.enterText(titleField, title);
      await tester.pump();
      String typedTitle() => tester
          .widget<EditableText>(
            find.descendant(
              of: titleField,
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;
      expect(typedTitle(), title);

      final dialog = find.byType(TenturaConfirmDialog);
      Finder dialogText(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      final prompt = dialogText('Discard this request?');
      final keepEditing = dialogText('Keep editing');
      final discard = dialogText('Discard');
      await browserBack(tester);
      await pumpUntilVisible(tester, prompt);
      expect(prompt, findsOneWidget);
      expect(
        dialogText("It's not complete enough to save as a draft yet."),
        findsOneWidget,
      );
      expect(keepEditing, findsOneWidget);
      expect(discard, findsOneWidget);
      // The browser has already traversed history. The app keeps the editor
      // route until a decision, restoring the browser URL on Keep editing.
      expect(router.currentUrl, editorRoute);
      expect(editor, findsOneWidget);
      await tapAndSettle(tester, keepEditing);
      expect(dialog, findsNothing);
      expect(browserRoute(), editorUrl);
      expect(editor, findsOneWidget);
      expect(typedTitle(), title);

      await browserBack(tester);
      await pumpUntilVisible(tester, prompt);
      expect(prompt, findsOneWidget);
      await tapAndSettle(tester, discard);
      await pumpUntil(
        tester,
        () => browserRoute() == backTarget && work.evaluate().isNotEmpty,
        label: 'Discard reaches the original My work history entry',
      );
      expect(editor, findsNothing);

      // The authenticated My work desk reads real data: the incomplete
      // Request must not have appeared among this author's server drafts.
      final drafts = find.textContaining(RegExp(r'^Drafts\b'));
      await pumpUntilVisible(tester, drafts);
      await tapAndSettle(tester, drafts.first);
      await pumpUntilVisible(tester, find.text('No drafts'));
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
