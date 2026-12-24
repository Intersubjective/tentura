@Tags(['repo-files'])
library;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Mock;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/data/repository/platform_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/geo/ui/dialog/choose_location_dialog.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/privacy/geo_picker_dependencies.dart';
import '../../support/privacy/maps_scripts_native.dart'
    if (dart.library.js_interop) '../../support/privacy/maps_scripts_web.dart';
import '../../support/privacy/privacy_choices_contract.dart';
import '../../support/privacy/push_choice_storage_native.dart'
    if (dart.library.js_interop) '../../support/privacy/push_choice_storage_web.dart';
import '../../support/privacy/recording_geolocator.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../settings/noisy_wall_screen_support.dart';
import '../settings/settings_reset_counters_support.dart';

void main() {
  final map = find.byKey(const Key('test-map-surface'));
  final allow = findConsentControl(allowMapsId);
  final decline = findConsentControl(declineMapsId);
  final open = find.byKey(const Key('test-open-picker'));
  late RecordingGeolocator platform;
  late SettingsRepositoryPort Function() openStorage;

  setUp(() {
    openStorage = newPushChoiceStorage();
    addTearDown(GetIt.I.reset);
    GetIt.I.registerSingleton<SettingsRepositoryPort>(openStorage());
    registerGeoPickerDependencies();
    platform = installRecordingGeolocator();
  });

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> mount(WidgetTester tester, {Widget? home}) async {
    // Ensure the SQLite connection is ready before the dialog's first build.
    await tester.runAsync(GetIt.I<SettingsRepositoryPort>().getAppId);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home:
            home ??
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  key: const Key('test-open-picker'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    useSafeArea: false,
                    builder: (_) => ChooseLocationDialog(
                      mapBuilder: (_, _, _, _) => const SizedBox.expand(
                        key: Key('test-map-surface'),
                      ),
                    ),
                  ),
                  child: const Text('Open picker'),
                ),
              ),
            ),
      ),
    );
  }

  testWidgets(
    'declining location keeps the map and geolocation off on reopening',
    (tester) async {
      await usePhoneSurface(tester);
      await mount(tester);
      await openPicker(tester);
      expect(map, findsNothing, reason: 'Ask before building the map');
      expect(allow, findsOneWidget);
      expect(decline, findsOneWidget);
      expect(platform.calls, isEmpty);

      if (kIsWeb) expect(mapsScriptUrls(), isEmpty);
      await tester.tap(decline);
      await tester.pumpAndSettle();
      expect(map, findsNothing);
      expect(platform.calls, isEmpty);
      expect(await readMapsChoice(openStorage()), isFalse);
      if (kIsWeb) expect(mapsScriptUrls(), isEmpty);
      // Declining may close the dialog or leave it showing the explanation.
      await tester.pumpWidget(const SizedBox.shrink());
      await mount(tester);
      await openPicker(tester);
      expect(
        allow,
        findsOneWidget,
        reason: 'Declining must not enable location',
      );
      expect(map, findsNothing);
      expect(platform.calls, isEmpty);
    },
  );

  testWidgets(
    'allowing location opens the map and remembers the choice next time',
    (tester) async {
      await usePhoneSurface(tester);
      await mount(tester);
      await openPicker(tester);
      expect(
        allow,
        findsOneWidget,
        reason: 'A new device needs an explicit choice',
      );
      expect(platform.calls, isEmpty);
      if (kIsWeb) expect(mapsScriptUrls(), isEmpty);
      await tester.tap(allow);
      await tester.pumpAndSettle();
      expect(await readMapsChoice(openStorage()), isTrue);
      if (kIsWeb) {
        expect(mapsBootstrapUrls().map((url) => url.queryParameters['key']), [
          consentTestMapsKey,
        ]);
      }
      expect(map, findsOneWidget);
      expect(allow, findsNothing);

      await tester.tap(find.byKey(const Key('ChooseLocation.Close')));
      await tester.pumpAndSettle();
      await openPicker(tester);
      expect(map, findsOneWidget);
      expect(
        allow,
        findsNothing,
        reason: 'An accepted choice survives reopening',
      );
      if (kIsWeb) expect(mapsBootstrapUrls(), hasLength(1));
    },
  );

  testWidgets(
    'the Maps settings switch persists and withdrawing restores the picker prompt',
    (tester) async {
      await usePhoneSurface(tester);
      addTearDown(registerReconcilePortForScreenTest());
      addTearDown(registerNoisyWallForScreenTest());
      final log = Logger('maps-settings');
      final local = EmptyAuthLocal();
      final remote = EmptyAuthRemote();
      final auth = _Auth();
      final authCase = buildTestAuthCase(local, remote);
      final account = AccountCase(
        local,
        remote,
        PlatformRepository(log: log),
        _Profile(),
        env: const Env(),
        logger: log,
      );
      final router = _Router();
      final choice = findConsentControl(mapsChoiceId);
      final mapSwitch = find.descendant(
        of: choice,
        matching: find.byType(Switch),
        matchRoot: true,
      );

      Future<void> openSettings({bool freshRepository = false}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        if (freshRepository) {
          await GetIt.I.unregister<SettingsRepositoryPort>();
          GetIt.I.registerSingleton<SettingsRepositoryPort>(
            openStorage(),
          );
        }
        if (GetIt.I.isRegistered<SettingsCubit>()) {
          await GetIt.I.unregister<SettingsCubit>();
        }
        final settings = SettingsCubit(
          authCase: authCase,
          authCubit: auth,
          accountCase: account,
          settingsRepository: GetIt.I<SettingsRepositoryPort>(),
          effects: FakeUiEffectPort(),
        );
        addTearDown(settings.close);
        GetIt.I.registerSingleton<SettingsCubit>(settings);
        await mount(
          tester,
          home: TenturaResponsiveScope(
            child: RouterScope(
              controller: router,
              stateHash: 0,
              inheritableObserversBuilder: () => const [],
              child: StackRouterScope(
                controller: router,
                stateHash: 0,
                child: const SettingsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          choice,
          findsOneWidget,
          reason: 'Provide a device Maps and location switch',
        );
        expect(mapSwitch, findsOneWidget);
      }

      Future<void> toggle() async {
        await tester.ensureVisible(mapSwitch);
        await tester.tap(mapSwitch);
        await tester.pumpAndSettle();
      }

      GetIt.I.registerSingleton<AuthCubit>(auth);
      await openSettings();
      expect(tester.widget<Switch>(mapSwitch).value, isFalse);
      // Run this scenario by itself in Chrome so the document starts without
      // a previously loaded SDK. A combined run must still respect deduplication.
      await toggle();
      expect(await readMapsChoice(openStorage()), isTrue);
      if (kIsWeb) {
        expect(
          mapsBootstrapUrls().map((url) => url.queryParameters['key']),
          [consentTestMapsKey],
          reason: 'Settings opt-in must start the configured Maps SDK',
        );
      }
      await openSettings(freshRepository: true);
      expect(tester.widget<Switch>(mapSwitch).value, isTrue);
      await mount(tester);
      await openPicker(tester);
      if (kIsWeb) expect(mapsBootstrapUrls(), hasLength(1));
      expect(
        map,
        findsOneWidget,
        reason: 'Settings opt-in is shared with the picker',
      );

      await openSettings();
      await toggle();
      await openSettings(freshRepository: true);
      expect(tester.widget<Switch>(mapSwitch).value, isFalse);
      await mount(tester);
      platform.calls.clear();
      await openPicker(tester);
      expect(allow, findsOneWidget);
      expect(map, findsNothing);
      expect(platform.calls, isEmpty);
    },
  );
}

class _Profile extends Mock implements ProfileRepositoryPort {}

class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime.utc(2026),
    currentAccountId: 'Uviewer000001',
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Router extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}
