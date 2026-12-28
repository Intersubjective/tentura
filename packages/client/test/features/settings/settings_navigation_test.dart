@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/features/notification_settings/ui/screen/notification_settings_screen.dart';
import 'package:tentura/features/settings/ui/screen/chat_background_screen.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/features/statement/ui/screen/statements_screen.dart';
import 'package:tentura/ui/dialog/show_seed_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

import '../credentials/connected_assistants_test_support.dart';

void main() {
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);

  Finder row(String title) => find.descendant(
    of: find.byType(SettingsScreen),
    matching: find.widgetWithText(TenturaMenuTile, title),
  );

  // The view feeds MediaQuery, the surface size feeds layout.
  Future<void> useDesktop(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  // The test server answers no preferences: the error snack bar would cover
  // the controls.
  Future<void> clearErrors(WidgetTester tester) async {
    tester
        .firstState<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .clearSnackBars();
    await settleAccessScreen(tester);
  }

  /// The page fills the pane right of the rail, its content a centred column.
  void expectOwnPage(WidgetTester tester, Type screen, {required String back}) {
    expect(find.byType(screen), findsOneWidget);
    final page = tester.getRect(
      find.descendant(of: find.byType(screen), matching: find.byType(Scaffold)),
    );
    final rail = tester.getRect(find.byType(NavigationRail));
    expect(page.left, closeTo(rail.right, 1));
    expect(page.right, 1440);
    final column = tester.getRect(
      find
          .descendant(
            of: find.descendant(
              of: find.byType(screen),
              matching: find.byType(TenturaContentColumn),
            ),
            matching: find.byType(ConstrainedBox),
          )
          .first,
    );
    expect(column.width, lessThan(page.width));
    expect(column.center.dx, closeTo(page.center.dx, 1));
    expect(
      tester
          .widget<AutoLeadingWithFallback>(
            find.descendant(
              of: find.byType(screen),
              matching: find.byType(AutoLeadingWithFallback),
            ),
          )
          .fallbackPath,
      back,
    );
  }

  accessWidgetTest('a wide window opens each page in place of the list', (
    tester,
    app,
  ) async {
    await useDesktop(tester);
    await app.start(path: kPathSettings, locale: locale);
    await settleAccessScreen(tester);
    expectOwnPage(tester, SettingsScreen, back: kPathProfile);
    expect(find.byType(CredentialsScreen), findsNothing);

    for (final (title, screen) in [
      (l10n.signInsAndAccess, CredentialsScreen),
      (l10n.chatBackgroundTitle, ChatBackgroundScreen),
      (l10n.notificationSettings, NotificationSettingsScreen),
      (l10n.statementsManage, StatementsScreen),
    ]) {
      await clearErrors(tester);
      await tester.ensureVisible(row(title));
      await settleAccessScreen(tester);
      final before = tester.getTopLeft(row(title));

      await tapAccessControl(tester, row(title));
      expectOwnPage(tester, screen, back: kPathSettings);
      expect(find.byType(SettingsScreen), findsNothing);

      await clearErrors(tester);
      await tapAccessControl(tester, find.byType(BackButton));
      expect(app.router.currentPath, kPathSettings);
      expect(find.byType(screen), findsNothing);
      // The list is where the person left it.
      expect(tester.getTopLeft(row(title)), before, reason: title);
    }
    expect(tester.takeException(), isNull);
    // Let the request deadlines of the visited pages pass.
    await tester.pump(const Duration(seconds: 15));
  });

  accessWidgetTest('a link to a page leads Back to the list', (
    tester,
    app,
  ) async {
    await useDesktop(tester);
    await app.start(path: kPathStatements, locale: locale);
    await settleAccessScreen(tester);

    expectOwnPage(tester, StatementsScreen, back: kPathSettings);
    await tapAccessControl(tester, find.byType(AutoLeadingWithFallback));
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  accessWidgetTest('the seed is read again when it is asked for', (
    tester,
    app,
  ) async {
    await app.signInExisting();
    unawaited(app.router.navigatePath(kPathSettings));
    await settleAccessScreen(tester);
    final accountId = GetIt.I<AuthCubit>().state.currentAccountId;
    await const FlutterSecureStorage().write(
      key: 'Auth:Id:$accountId',
      value: 'seed-of-now',
    );

    await tapAccessControl(
      tester,
      row(lookupL10n(const Locale('en')).showSeed),
    );

    expect(
      tester.widget<ShowSeedDialog>(find.byType(ShowSeedDialog)).seed,
      'seed-of-now',
    );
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
    expect(find.byType(SettingsScreen), findsNothing);
    expect(await app.router.maybePop(), isTrue);
    await settleAccessScreen(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });
}
