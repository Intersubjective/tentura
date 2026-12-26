// Publishing a «Copy an existing one» copy leaves no create form behind: one
// browser Back from the published Post or Request returns to where the create
// flow was opened.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

/// Picks the source named [source] through «Copy an existing one».
Future<void> _copy(WidgetTester tester, Finder field, String source) async {
  await pumpUntilVisible(tester, field);
  final l10n = L10n.of(tester.element(field))!;
  // A Post keeps the action in its «⋮» menu, a Request shows it on the form.
  final postMenu = find.descendant(
    of: find.byType(PostCreateScreen),
    matching: find.byIcon(Icons.more_vert),
  );
  if (postMenu.evaluate().isNotEmpty) await tapAndSettle(tester, postMenu);
  await tapAndSettle(tester, find.text(l10n.copyExistingAction));
  final row = find.text(source);
  await pumpUntilVisible(tester, row);
  await tapAndSettle(tester, row);
}

Future<void> _expectBackTo(
  WidgetTester tester,
  Uri opener,
  Type composer, {
  required String publishedPath,
}) async {
  await pumpUntil(
    tester,
    () => browserRoute().path.startsWith('$publishedPath/'),
    label: 'the published copy is open',
  );
  await pumpSettleBounded(tester);
  await browserBack(tester);
  await pumpUntil(
    tester,
    () => browserRoute() == opener,
    label: 'one browser Back returns to the starting address',
  );
  await pumpSettleBounded(tester);
  expect(find.byType(composer), findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'one browser Back from a published Post or Request copy returns to the '
    'screen the create form was opened from',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('copy-existing-back'),
      );
      await loginAs(tester, fixture.authorEmail);
      final postBody = uniqueRequestTitle('IT copy source post');
      await createPublishedPost(
        body: postBody,
        recipientIds: [fixture.helperUserId],
      );
      final requestTitle = uniqueRequestTitle('IT copy source request');
      await createPublishedBeacon(
        title: requestTitle,
        description: 'Source of a copy',
      );

      await goToPath(tester, kPathConversations);
      await pumpSettleBounded(tester);
      var opener = browserRoute();
      unawaited(GetIt.I<AppNavigator>().createPost());
      final body = find.byKey(PostCreateScreen.textFieldKey);
      await _copy(tester, body, postBody);
      await pumpUntilVisible(
        tester,
        find.descendant(of: body, matching: find.text(postBody)),
      );
      await tapAndSettle(
        tester,
        find.byKey(PostCreateScreen.nextButtonKey),
      );
      final recipient = find.byKey(
        TestIds.key(TestIds.forwardRecipient(fixture.helperUserId)),
      );
      await pumpUntilVisible(tester, recipient);
      await tapAndSettle(tester, recipient);
      final l10n = L10n.of(tester.element(recipient))!;
      await tapAndSettle(tester, find.text(l10n.postCreateSendToCount(1)));
      await _expectBackTo(
        tester,
        opener,
        PostCreateScreen,
        publishedPath: kPathPostView,
      );

      await goToPath(tester, kPathMyWork);
      await pumpSettleBounded(tester);
      opener = browserRoute();
      unawaited(GetIt.I<AppNavigator>().createBeacon());
      final title = find.byKey(TestIds.key(TestIds.requestTitle));
      await _copy(tester, title, requestTitle);
      await pumpUntilVisible(
        tester,
        find.descendant(
          of: title,
          matching: find.text('Copy of $requestTitle'),
        ),
      );
      await tapAndSettle(
        tester,
        find.byKey(TestIds.key(TestIds.requestRecipientsTab)),
      );
      final publish = find.byKey(TestIds.key(TestIds.requestMakeLive));
      await pumpUntilVisible(tester, publish);
      await tapAndSettle(tester, publish);
      await _expectBackTo(
        tester,
        opener,
        BeaconCreateScreen,
        publishedPath: kPathBeaconView,
      );
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
