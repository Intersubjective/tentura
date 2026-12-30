import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/phone_surface.dart' show kNarrowPhoneSurface, kPhoneSurface, usePhoneSurface;
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_create/fake_beacon_ports.dart';
import 'noisy_wall_screen_support.dart';
import 'settings_reset_counters_support.dart';

class _Account extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime.utc(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Viewer extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: Profile(id: 'U1'));

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _Settings extends Fake implements SettingsCubit {
  @override
  Future<String?> tryGetCurrentAccountSeed() async => null;

  @override
  SettingsState get state => const SettingsState();

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

void main() {
  testWidgets(
    'every Settings heading is in sentence case on its card edge, RU 375×667',
    (tester) async {
      await usePhoneSurface(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      final viewer = _Viewer();
      final getIt = GetIt.I..pushNewScope();
      addTearDown(getIt.popScope);
      getIt
        ..registerSingleton<AuthCubit>(_Account())
        ..registerSingleton<ProfileCubit>(viewer)
        ..registerSingleton<SettingsCubit>(_Settings());
      addTearDown(registerNoisyWallForScreenTest());
      addTearDown(registerReconcilePortForScreenTest());
      final l10n = lookupL10n(const Locale('ru'));
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: wrapWithMockStackRouter(
              BlocProvider<ProfileCubit>.value(
                value: viewer,
                child: const SettingsScreen(peopleTagsEnabled: false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cards fill the list, so the shared start edge is the first card's.
      final edge = tester.getTopLeft(find.byType(Card).first).dx;
      final headings = find.byType(TenturaSectionHeader, skipOffstage: false);
      expect(headings, findsAtLeast(3));
      for (final heading in headings.evaluate()) {
        final label = (heading.widget as TenturaSectionHeader).label;
        expect(label, isNot(label.toUpperCase()), reason: label);
        final text = find.descendant(
          of: find.byWidget(heading.widget, skipOffstage: false),
          matching: find.text(label, skipOffstage: false),
          skipOffstage: false,
        );
        expect(text, findsOneWidget, reason: 'Shown as written: $label');
        expect(tester.getTopLeft(text).dx, closeTo(edge, .5), reason: label);
      }
      expect(find.text(l10n.settingsSectionAccount), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Request composer Details heading shares start edge, RU 375×667',
    (
      tester,
    ) async {
      GetIt.I.registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'));
      addTearDown(() async {
        if (GetIt.I.isRegistered<Env>()) {
          await GetIt.I.unregister<Env>();
        }
      });

      await usePhoneSurface(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      final l10n = lookupL10n(const Locale('ru'));
      final cubit = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: FakeBeaconWritePort()),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: BlocProvider<BeaconCreateCubit>.value(
                value: cubit,
                child: const Form(child: InfoTab()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text(l10n.beaconCreateDetailsLabel),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final heading = find.text(l10n.beaconCreateDetailsLabel);
      expect(heading, findsOneWidget);
      expect(l10n.beaconCreateDetailsLabel, 'Детали');
      final group = find.ancestor(
        of: heading,
        matching: find.byType(TenturaMenuGroup),
      );
      final card = find.descendant(of: group, matching: find.byType(Card));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(heading).dx,
        closeTo(tester.getTopLeft(card).dx, .5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Settings headings stay on the card edge at 320×568 RU text scale 2.0',
    (tester) async {
      await usePhoneSurface(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kNarrowPhoneSurface;
      addTearDown(tester.view.reset);
      final viewer = _Viewer();
      final getIt = GetIt.I..pushNewScope();
      addTearDown(getIt.popScope);
      getIt
        ..registerSingleton<AuthCubit>(_Account())
        ..registerSingleton<ProfileCubit>(viewer)
        ..registerSingleton<SettingsCubit>(_Settings());
      addTearDown(registerNoisyWallForScreenTest());
      addTearDown(registerReconcilePortForScreenTest());
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: wrapWithMockStackRouter(
                BlocProvider<ProfileCubit>.value(
                  value: viewer,
                  child: const SettingsScreen(peopleTagsEnabled: false),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final edge = tester.getTopLeft(find.byType(Card).first).dx;
      final headings = find.byType(TenturaSectionHeader, skipOffstage: false);
      expect(headings, findsAtLeast(3));
      for (final heading in headings.evaluate()) {
        final label = (heading.widget as TenturaSectionHeader).label;
        final text = find.descendant(
          of: find.byWidget(heading.widget, skipOffstage: false),
          matching: find.text(label, skipOffstage: false),
          skipOffstage: false,
        );
        expect(tester.getTopLeft(text).dx, closeTo(edge, .5), reason: label);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'every Settings heading aligns with the first card edge, RU landscape 667×375',
    (tester) async {
      await usePhoneSurface(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(667, 375);
      addTearDown(tester.view.reset);
      final viewer = _Viewer();
      final getIt = GetIt.I..pushNewScope();
      addTearDown(getIt.popScope);
      getIt
        ..registerSingleton<AuthCubit>(_Account())
        ..registerSingleton<ProfileCubit>(viewer)
        ..registerSingleton<SettingsCubit>(_Settings());
      addTearDown(registerNoisyWallForScreenTest());
      addTearDown(registerReconcilePortForScreenTest());
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: wrapWithMockStackRouter(
              BlocProvider<ProfileCubit>.value(
                value: viewer,
                child: const SettingsScreen(peopleTagsEnabled: false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final edge = tester.getTopLeft(find.byType(Card).first).dx;
      final headings = find.byType(TenturaSectionHeader, skipOffstage: false);
      expect(headings, findsAtLeast(3));
      for (final heading in headings.evaluate()) {
        final label = (heading.widget as TenturaSectionHeader).label;
        final text = find.descendant(
          of: find.byWidget(heading.widget, skipOffstage: false),
          matching: find.text(label, skipOffstage: false),
          skipOffstage: false,
        );
        expect(tester.getTopLeft(text).dx, closeTo(edge, .5), reason: label);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
