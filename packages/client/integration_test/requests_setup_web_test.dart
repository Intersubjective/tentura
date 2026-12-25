import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/env.dart';
import 'package:tentura/data/service/firebase_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/notification/data/repository/fcm_local_repository.dart';
import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'short Russian Requests shows the first card and one setup chip without scrolling',
    (tester) async {
      await _launch(tester);
      final runId = uniqueRunId('short-requests-setup');
      const title = 'Ремонт садовой ограды';
      final fixture = await bootstrapFixture(runId: runId);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await createPublishedBeacon(title: title);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('ru');
      await _openRequests(tester);

      final screen = find.byType(MyWorkScreen);
      final context = tester.element(screen);
      final desk = context.read<MyWorkCubit>().state;
      expect(desk.visibleCards.first.beacon.title, title);
      expect(Localizations.localeOf(context).languageCode, 'ru');
      // Headless Chrome's outer height is 518 here; the app gets 375.
      final viewport = MediaQuery.sizeOf(context);
      expect(viewport, const Size(667, 375));
      final list = find.descendant(
        of: screen,
        matching: find.byType(CustomScrollView),
      );
      final scroll = tester.widget<CustomScrollView>(list).controller!;
      expect(scroll.offset, 0);
      expect(find.byType(TenturaSetupChip).hitTestable(), findsOneWidget);
      expect(find.byType(TenturaSetupChip), findsOneWidget);
      final firstCard = find.descendant(
        of: list,
        matching: find.widgetWithText(BeaconCardShell, title),
      );
      expect(firstCard, findsOneWidget);
      final requestTitle = find.descendant(
        of: firstCard,
        matching: find.text(title),
      );
      expect(requestTitle, findsOneWidget);
      final visibleList = tester
          .getRect(list)
          .intersect(Offset.zero & viewport);
      final cardBounds = tester.getRect(firstCard);
      expect(
        cardBounds.top,
        inInclusiveRange(visibleList.top, visibleList.bottom),
      );
      final titleBounds = tester.getRect(requestTitle);
      expect(titleBounds.top, greaterThanOrEqualTo(visibleList.top));
      expect(titleBounds.bottom, lessThanOrEqualTo(visibleList.bottom));
      expect(requestTitle.hitTestable(), findsOneWidget);
      expect(find.byType(EmailDiscoverabilityControl), findsNothing);
      expect(find.byType(NotificationPermissionBanner), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() ==
              'NotificationPermissionPromptFrame',
        ),
        findsNothing,
      );
    },
  );

  testWidgets('browser permission is requested only when Turn on is tapped', (
    tester,
  ) async {
    final browser = await _launch(tester);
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
    await _openRequests(tester);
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
      final browser = await _launch(tester);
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
}

Future<_BrowserPermission> _launch(WidgetTester tester) async {
  expect(kIsWeb, isTrue);
  final browser = _BrowserPermission();
  addTearDown(browser.restore);
  await launchApp(() async {
    // Synthetic configuration enables the shipped Firebase/FlutterFire
    // stack without credentials. A "default" browser answer prevents token
    // registration. Only the native requestPermission function is stubbed.
    final getIt = GetIt.I;
    getIt
      ..registerSingleton<Env>(
        const Env(
          firebaseApiKey: 'AIza-test-only',
          firebaseAppId: '1:123456789:web:0123456789abcdef',
          firebaseProjectId: 'tentura-local-e2e',
          firebaseMessagingSenderId: '123456789',
        ),
      )
      ..skipDoubleRegistration = true;
    try {
      await app.main();
    } finally {
      getIt.skipDoubleRegistration = false;
    }
  });
  await pumpSettleBounded(tester);
  expect(GetIt.I<FirebaseService>().isInitialized, isTrue);
  expect(GetIt.I<FcmLocalRepositoryPort>(), isA<FcmLocalRepository>());
  expect(web.Notification.permission, 'default');
  return browser;
}

Future<void> _openRequests(WidgetTester tester) async {
  final getIt = GetIt.I;
  final id = getIt<AuthCubit>().state.currentAccountId;
  final orientation = getIt<HomeOrientationPreferencesPort>();
  await orientation.setActivated(userId: id);
  await orientation.setOrientationDismissed(userId: id);
  await goToPath(tester, kPathMyWork);
  final desk = find.byType(MyWorkScreen);
  final email = getIt<EmailDiscoverabilityCubit>();
  await pumpUntil(
    tester,
    () {
      if (desk.evaluate().isEmpty) return false;
      final state = tester.element(desk).read<MyWorkCubit>().state;
      return state.firstLoadDone &&
          email.state != null &&
          getIt<FcmCubit>().state.showsPermissionPrompt;
    },
    label:
        'Requests, the email setting and undecided browser permission have loaded',
  );
  await pumpSettleBounded(tester);
}

@JS('Notification')
external JSObject get _notification;

/// Count actual JS calls without opening a native, non-automatable prompt.
class _BrowserPermission {
  _BrowserPermission() {
    _original = _notification['requestPermission'];
    _notification['requestPermission'] = (() {
      requests++;
      return Future.value('default'.toJS).toJS;
    }).toJS;
  }

  late final JSAny? _original;
  int requests = 0;

  void restore() => _notification['requestPermission'] = _original;
}
