import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/mock_stack_router_scope.dart';
import '../../support/settings_switch_semantics_expectations.dart';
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

class _GeoRepositoryFake extends Fake implements GeoRepository {
  @override
  Future<bool> mapsAndLocationEnabled() async => false;

  @override
  Future<void> setMapsAndLocationEnabled(bool enabled) async {}
}

final _l10n = L10nEn();

void main() {
  late _GeoRepositoryFake geo;

  setUp(() {
    geo = _GeoRepositoryFake();
  });

  testWidgets(
    'assistive technology sees one named switch for maps and location',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final getIt = GetIt.I..pushNewScope();
      addTearDown(getIt.popScope);
      getIt
        ..registerSingleton<AuthCubit>(_Account())
        ..registerSingleton<ProfileCubit>(_Viewer())
        ..registerSingleton<SettingsCubit>(_Settings())
        ..registerSingleton<GeoRepository>(geo);
      addTearDown(registerNoisyWallForScreenTest());
      addTearDown(registerReconcilePortForScreenTest());

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: wrapWithMockStackRouter(
              BlocProvider<ProfileCubit>.value(
                value: _Viewer(),
                child: const SettingsScreen(peopleTagsEnabled: false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      try {
        final row = find.widgetWithText(TenturaMenuTile, _l10n.settingsMapsChoice);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expectSingleNamedSwitch(
          tester,
          control: find.descendant(of: row, matching: find.byType(Switch)),
          label: find.text(_l10n.settingsMapsChoice),
          name: _l10n.settingsMapsChoice,
          value: false,
        );
      } finally {
        semantics.dispose();
      }
    },
  );
}
