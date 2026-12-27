@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/capability/ui/screen/routing_mute_screen.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/features/notification_settings/ui/screen/notification_settings_screen.dart';
import 'package:tentura/features/settings/ui/screen/assistant_onboarding_screen.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../credentials/connected_assistants_test_support.dart';

void main() {
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);

  Finder row(String title) => find.descendant(
    of: find.byType(SettingsListPane),
    matching: find.widgetWithText(TenturaMenuTile, title),
  );
  bool selected(WidgetTester tester, String title) =>
      tester.widget<TenturaMenuTile>(row(title)).selected;

  // The view feeds MediaQuery, the surface size feeds layout.
  Future<void> useDesktop(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  accessWidgetTest('a wide window opens each page beside the list', (
    tester,
    app,
  ) async {
    await useDesktop(tester);
    await app.start(path: kPathSettings, locale: locale);
    await settleAccessScreen(tester);

    // The first page fills the pane before anything is chosen.
    expect(find.byType(CredentialsScreen), findsOneWidget);
    expect(selected(tester, l10n.signInsAndAccess), isTrue);

    for (final (title, screen) in [
      (l10n.notificationSettings, NotificationSettingsScreen),
      (l10n.settingsRoutingMute, RoutingMuteScreen),
      (l10n.assistantOnboardingTitle, AssistantOnboardingScreen),
    ]) {
      // The test server answers no preferences: the error snack bar would
      // cover the list.
      tester
          .firstState<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
          .clearSnackBars();
      await settleAccessScreen(tester);
      await tapAccessControl(tester, row(title));
      expect(find.byType(screen), findsOneWidget, reason: title);
      expect(find.byType(SettingsListPane), findsOneWidget);
      expect(selected(tester, title), isTrue);
      expect(selected(tester, l10n.signInsAndAccess), isFalse);
    }
    expect(app.router.currentPath, kPathAssistantOnboarding);

    // The pages replaced each other: one Back leads to Settings itself.
    expect(await app.router.maybePop(), isTrue);
    await settleAccessScreen(tester);
    expect(app.router.currentPath, kPathSettings);
    expect(tester.takeException(), isNull);
    // Let the request deadlines of the visited pages pass.
    await tester.pump(const Duration(seconds: 15));
  });

  accessWidgetTest('a link to a page shows the list beside it', (
    tester,
    app,
  ) async {
    await useDesktop(tester);
    await app.start(path: kPathRoutingMute, locale: locale);
    await settleAccessScreen(tester);

    expect(find.byType(RoutingMuteScreen), findsOneWidget);
    expect(selected(tester, l10n.settingsRoutingMute), isTrue);
  });

  accessWidgetTest('a phone opens a page over the whole screen', (
    tester,
    app,
  ) async {
    await app.start(path: kPathSettings, locale: locale);
    await settleAccessScreen(tester);
    expect(find.byType(CredentialsScreen), findsNothing);

    await tapAccessControl(tester, row(l10n.notificationSettings));

    expect(find.byType(NotificationSettingsScreen), findsOneWidget);
    expect(find.byType(SettingsListPane), findsNothing);
    expect(await app.router.maybePop(), isTrue);
    await settleAccessScreen(tester);
    expect(find.byType(SettingsListPane), findsOneWidget);
  });
}
