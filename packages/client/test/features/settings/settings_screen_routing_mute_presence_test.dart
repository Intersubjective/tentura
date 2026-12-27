import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/statement_app_harness.dart';
import 'noisy_wall_screen_support.dart';
import 'settings_reset_counters_support.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

class _FakeAuthCubit extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _FakeSettingsCubit extends Fake implements SettingsCubit {
  @override
  SettingsState get state =>
      const SettingsState(visibleVersion: 'test', introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();

  @override
  Future<String?> tryGetCurrentAccountSeed() async => null;
}

void main() {
  statementTest(
    'Settings leads to Statements beside People tags and Notifications',
    (tester, app) async {
      app.peer.answers['statementOwnList'] = (_) => [
        ownRow(
          '1',
          subject: accountA,
          text: 'I repair bicycles.',
          status: 'published',
        ),
      ];
      app.peer.answers['statementProfileList'] = (_) => [
        profileRow(
          '1',
          author: accountA,
          subject: accountA,
          text: 'I repair bicycles.',
        ),
      ];
      await app.openAt(kPathSettings);
      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.peopleTagsScreenTitle), findsOneWidget);
      expect(find.text(l10n.notificationSettings), findsOneWidget);
      expect(find.text('Tags others can give me'), findsNothing);

      final entry = find.widgetWithText(TenturaMenuTile, 'Manage statements');
      expect(entry, findsOneWidget);
      double top(Finder row) => tester.getTopLeft(row).dy;
      expect(
        top(entry),
        allOf(
          greaterThan(top(find.text(l10n.notificationSettings))),
          lessThan(top(find.text(l10n.peopleTagsScreenTitle))),
        ),
        reason: 'Between Notifications and People tags',
      );
      await tester.tap(entry);
      await app.settle();
      expect(find.text('Statements'), findsOneWidget);
      expect(find.text('I repair bicycles.'), findsOneWidget);

      await app.goBack();
      expect(entry, findsOneWidget);
    },
  );

  testWidgets('Settings stores the noisy-wall choice made next to it', (
    tester,
  ) async {
    final getIt = GetIt.I;
    final authCubit = _FakeAuthCubit();
    final settingsCubit = _FakeSettingsCubit();
    var registeredAuth = false;
    var registeredSettings = false;
    var registeredEffects = false;

    if (!getIt.isRegistered<AuthCubit>()) {
      getIt.registerSingleton<AuthCubit>(authCubit);
      registeredAuth = true;
    }
    if (!getIt.isRegistered<SettingsCubit>()) {
      getIt.registerSingleton<SettingsCubit>(settingsCubit);
      registeredSettings = true;
    }
    if (!getIt.isRegistered<UiEffectPort>()) {
      getIt.registerSingleton<UiEffectPort>(FakeUiEffectPort());
      registeredEffects = true;
    }

    addTearDown(registerReconcilePortForScreenTest());
    final trustPreferences = FakeTrustPreferenceRepository();
    addTearDown(registerNoisyWallForScreenTest(trustPreferences));

    final router = RootRouter(
      Logger('test'),
      authCubit,
      settingsCubit,
      PostJoinNavigationCubit(),
    );
    addTearDown(() {
      router.dispose();
      if (registeredAuth && getIt.isRegistered<AuthCubit>()) {
        getIt.unregister<AuthCubit>();
      }
      if (registeredSettings && getIt.isRegistered<SettingsCubit>()) {
        getIt.unregister<SettingsCubit>();
      }
      if (registeredEffects && getIt.isRegistered<UiEffectPort>()) {
        getIt.unregister<UiEffectPort>();
      }
    });

    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) =>
            TenturaResponsiveScope(child: child ?? const SizedBox.shrink()),
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(kPathSettings),
          includePrefixMatches: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // In the same group as the way to the statements.
    expect(find.text('Manage statements'), findsOneWidget);
    expect(find.text(l10n.settingsNoisyWall), findsOneWidget);
    final noisySwitch = find.widgetWithText(
      TenturaMenuTile,
      l10n.settingsNoisyWall,
    );
    expect(
      tester
          .widget<Switch>(
            find.descendant(of: noisySwitch, matching: find.byType(Switch)),
          )
          .value,
      isFalse,
    );
    final noisyWallLabel = find.text(l10n.settingsNoisyWall);
    await tester.ensureVisible(noisyWallLabel);
    await tester.pumpAndSettle();
    await tester.tap(noisyWallLabel);
    await tester.pumpAndSettle();
    expect(trustPreferences.enabled, isTrue);
  });
}
