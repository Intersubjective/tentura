import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';
import 'support/requests_setup_web_harness.dart';
import 'support/reveal_forward_recipient.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    // Turn on persists device consent even when the browser stays undecided.
    // Each journey starts without consent; keep it intact during the journey.
    await GetIt.I
        .maybeGet<SettingsRepositoryPort>()
        ?.setPushNotificationsEnabled(false);
  });

  testWidgets('browser permission is requested only when Turn on is tapped', (
    tester,
  ) async {
    final browser = await launchRequestsSetupApp(tester);
    expect(browser.requests, 0, reason: 'boot must not prompt');
    // Calibrate the spy against the shipped repository and FlutterFire web
    // plugin before entering the signed-in flow. The browser remains undecided.
    final permission = await GetIt.I<FcmLocalRepositoryPort>()
        .requestPermission();
    expect(permission.authorized, isFalse);
    expect(browser.requests, 1, reason: 'FlutterFire calls the browser API');
    browser.requests = 0;
    final fixture = await bootstrapFixture(
      runId: uniqueRunId('setup-permission'),
    );
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await openRequestsForSetup(tester);
    expect(browser.requests, 0, reason: 'entering Requests must not prompt');
    final chip = find.byType(TenturaSetupChip).hitTestable();
    expect(chip, findsOneWidget);
    final l10n = L10n.of(tester.element(chip))!;
    await tapAndSettle(tester, chip);
    final panel = find.byWidgetPredicate(
      (w) => w is BottomSheet || w is Dialog,
    );
    expect(panel, findsOneWidget);
    expect(browser.requests, 0, reason: 'opening setup must not prompt');
    final turnOn = find.descendant(
      of: panel,
      matching: find.text(l10n.notificationPromptAllow),
    );
    expect(turnOn.hitTestable(), findsOneWidget);
    await tapAndSettle(tester, turnOn);
    expect(browser.requests, 1);
  });

  testWidgets(
    'notification settings explain first and ask the browser from the sheet',
    (tester) async {
      final browser = await launchRequestsSetupApp(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('settings-permission'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await goToPath(tester, kPathNotificationSettings);
      final row = find.byType(NotificationPermissionDeviceTile);
      await pumpUntilVisible(
        tester,
        find.descendant(of: row, matching: find.byType(ListTile)),
      );
      final l10n = L10n.of(tester.element(row))!;
      final sheet = find.byWidgetPredicate(
        (w) => w is BottomSheet || w is Dialog,
      );

      await tapAndSettle(
        tester,
        find.descendant(
          of: row,
          matching: find.text(l10n.notificationPromptAllow),
        ),
      );
      expect(sheet, findsOneWidget);
      expect(browser.requests, 0, reason: 'the sheet must not prompt');

      await tapAndSettle(
        tester,
        find.descendant(
          of: sheet,
          matching: find.text(l10n.notificationPromptAllow),
        ),
      );
      expect(browser.requests, 1);
      expect(sheet, findsNothing);
    },
  );

  // The tests below answer "Not now", which is remembered on this device, so
  // they stay after the ones that need the untouched Finish setup notice.
  for (final surface in ['Finish setup', 'notification settings']) {
    testWidgets(
      'Not now in $surface holds off the offer for that account only',
      (tester) async {
        final browser = await launchRequestsSetupApp(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('offer-snooze'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        if (surface == 'Finish setup') {
          await openRequestsForSetup(tester);
          final chip = find.byType(TenturaSetupChip).hitTestable();
          final l10n = L10n.of(tester.element(chip))!;
          await tapAndSettle(tester, chip);
          await tapAndSettle(
            tester,
            find.text(l10n.notificationPromptDismiss).hitTestable(),
          );
        } else {
          await goToPath(tester, kPathNotificationSettings);
          final row = find.byType(NotificationPermissionDeviceTile);
          await pumpUntilVisible(
            tester,
            find.descendant(of: row, matching: find.byType(ListTile)),
          );
          final l10n = L10n.of(tester.element(row))!;
          await tapAndSettle(
            tester,
            find.descendant(
              of: row,
              matching: find.text(l10n.notificationPromptAllow),
            ),
          );
          await tapAndSettle(
            tester,
            find.descendant(
              of: _modal,
              matching: find.text(l10n.notificationPromptDismiss),
            ),
          );
        }

        await _publishThroughEditor(
          tester,
          email: fixture.authorEmail,
          title: uniqueRequestTitle('Snoozed publish'),
        );
        await _expectNoOffer(tester);

        await logout(tester);
        await loginAs(tester, fixture.helperEmail);
        await _publishThroughEditor(
          tester,
          email: fixture.helperEmail,
          title: uniqueRequestTitle('Other account publish'),
        );
        await pumpUntilVisible(tester, _offer(tester));
        expect(browser.requests, 0, reason: 'an offer must not prompt');
      },
    );
  }

  testWidgets(
    'first publish and first help offer each explain notifications once, and '
    'only Turn on asks the browser',
    (tester) async {
      var browser = await launchRequestsSetupApp(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('offer-moments'),
      );
      final title = uniqueRequestTitle('Offer moments');
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      final requestId = await _publishThroughEditor(
        tester,
        email: fixture.authorEmail,
        title: title,
      );
      await pumpUntilVisible(tester, _offer(tester));
      expect(_offer(tester), findsOneWidget);
      expect(browser.requests, 0, reason: 'an offer must not prompt');
      await tapAndSettle(tester, _offerAction(tester, allow: false));
      expect(_offer(tester), findsNothing);
      expect(browser.requests, 0);

      browser.restore();
      // Unmount first, so the relaunch keeps nothing from the first run.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      browser = await launchRequestsSetupApp(tester);
      await loginAs(tester, fixture.authorEmail);
      await goToDeepLink(tester, '$kPathForwardBeacon/$requestId');
      final recipient = await revealForwardRecipientCheckbox(
        tester,
        fixture.helperUserId,
      );
      await tester.tap(recipient);
      await pumpSettleBounded(tester);
      await sendFromForwardPicker(tester);
      await dismissOkDialogIfPresent(tester);
      await _expectNoOffer(tester);

      // Another account on this device has its own first moment.
      await logout(tester);
      await offerHelpFromInbox(
        tester,
        fixture: fixture,
        requestTitle: title,
      );
      await pumpUntilVisible(tester, _offer(tester));
      expect(_offer(tester), findsOneWidget);
      expect(browser.requests, 0);
      await tapAndSettle(tester, _offerAction(tester, allow: true));
      expect(browser.requests, 1);
      expect(_offer(tester), findsNothing);
    },
  );
}

final _modal = find.byWidgetPredicate((w) => w is BottomSheet || w is Dialog);

L10n _l10n(WidgetTester tester) =>
    L10n.of(tester.element(find.byType(Scaffold).first))!;

Finder _offer(WidgetTester tester) => find.descendant(
  of: _modal,
  matching: find.text(_l10n(tester).notificationPromptTitle),
);

Finder _offerAction(WidgetTester tester, {required bool allow}) {
  final l10n = _l10n(tester);
  return find.descendant(
    of: _modal,
    matching: find.text(
      allow ? l10n.notificationPromptAllow : l10n.notificationPromptDismiss,
    ),
  );
}

Future<void> _expectNoOffer(WidgetTester tester) async {
  // Give a wrongly opened sheet time to arrive.
  await tester.pump(const Duration(seconds: 2));
  await pumpSettleBounded(tester);
  expect(_offer(tester), findsNothing);
}

/// Publishes a Request with no recipients from the signed-in editor and
/// returns its id.
Future<String> _publishThroughEditor(
  WidgetTester tester, {
  required String email,
  required String title,
}) async {
  // The editor helper reads English. Do not rely on the saved locale.
  await GetIt.I<SettingsCubit>().setLocalePreference('en');
  await createRequestReachRecipientsTab(
    tester,
    viewerEmail: email,
    title: title,
    needSlug: 'software',
  );
  // Saving the draft on the way here is not a moment to offer.
  expect(_offer(tester), findsNothing);
  final id = tester
      .element(find.byKey(const Key('BeaconCreate.FormBody')))
      .read<BeaconCreateCubit>()
      .state
      .draftId!;
  final publish = find.byKey(TestIds.key(TestIds.requestMakeLive));
  await tester.ensureVisible(publish);
  await tapAndSettle(tester, publish);
  await pumpUntilAsync(
    tester,
    () async =>
        (await GetIt.I<BeaconRepository>().fetchBeaconById(id)).status ==
        BeaconStatus.open,
    label: 'request published',
  );
  await pumpSettleBounded(tester);
  return id;
}
