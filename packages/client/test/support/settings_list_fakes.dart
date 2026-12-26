import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/attention/port/attention_reconcile_port.dart';
import 'package:tentura/domain/port/trust_preference_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../ui/effect/fake_ui_effect_port.dart';

/// What the Settings list reads. Pages opened beside it on a wide window need
/// this too; the test's own teardown resets [GetIt].
void registerSettingsListFakes() {
  if (!GetIt.I.isRegistered<UiEffectPort>()) {
    GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
  }
  GetIt.I
    ..registerSingleton<AuthCubit>(_FakeAuthCubit())
    ..registerSingleton<SettingsCubit>(_FakeSettingsCubit())
    ..registerSingleton<TrustPreferenceRepositoryPort>(_FakeTrustPreferences())
    ..registerSingleton<AttentionReconcilePort>(_FakeAttentionReconcile());
}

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

class _FakeTrustPreferences extends Fake
    implements TrustPreferenceRepositoryPort {
  @override
  Future<bool> fetchNoisyWallEnabled() async => false;
}

class _FakeAttentionReconcile extends Fake implements AttentionReconcilePort {}
