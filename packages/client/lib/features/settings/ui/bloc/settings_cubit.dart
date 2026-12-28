// ignore_for_file: prefer_void_public_cubit_methods

// ignore: avoid_flutter_imports
import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';
import 'package:synchronized/synchronized.dart';

import 'package:tentura/app/boot_step.dart';
import 'package:tentura/app/platform/landing_locale_handoff.dart';
import 'package:tentura/app/platform/landing_locale_handoff_logic.dart';
import 'package:tentura/env.dart';
import 'package:tentura/config/app_build_info.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';

import '../../domain/port/settings_repository_port.dart';
import 'settings_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'settings_state.dart';

/// Longest startup waits for the app version label (#878).
const kAppVersionTimeout = Duration(seconds: 5);

/// Global Cubit
@singleton
class SettingsCubit extends Cubit<SettingsState> {
  @FactoryMethod(preResolve: true)
  static Future<SettingsCubit> hydrated(
    Env env,
    AuthCase authCase,
    AuthCubit authCubit,
    AccountCase accountCase,
    PlatformRepositoryPort platformRepository,
    SettingsRepositoryPort settingsRepository,
    UiEffectPort effects,
  ) async {
    final isIntroEnabled = await settingsRepository.getIsIntroEnabled() ?? true;
    final themeModeName =
        await settingsRepository.getThemeModeName() ?? 'system';
    final landingLangQuery = readLandingLangQueryParam();
    final localePreferenceRaw = await settingsRepository.getLocalePreference();
    final localePreference = resolveLocalePreferenceAfterLandingHandoff(
      storedRaw: localePreferenceRaw,
      landingLangQuery: landingLangQuery,
    );
    if (landingLangQuery != null &&
        !storedLocalePreferenceBlocksLandingHandoff(localePreferenceRaw) &&
        localePreference != localePreferenceRaw) {
      await settingsRepository.setLocalePreference(localePreference);
    }
    stripLandingLangQueryParam();
    return SettingsCubit(
      authCase: authCase,
      authCubit: authCubit,
      accountCase: accountCase,
      settingsRepository: settingsRepository,
      effects: effects,
      state: SettingsState(
        introEnabled: isIntroEnabled,
        fieldActivityEnabled:
            await settingsRepository.getFieldActivityEnabled() ?? true,
        assistantConnectionHintDismissed: await settingsRepository
            .getAssistantConnectionHintDismissed(),
        visibleVersion: AppBuildInfo.formatVisibleVersionLabel(
          await bootStep(
            'app_version',
            () => appVersionOrEmpty(platformRepository),
          ),
        ),
        localePreference: localePreference,
        themeMode: ThemeMode.values.firstWhere(
          (themeMode) => themeMode.name == themeModeName,
          orElse: () => ThemeMode.system,
        ),
        chatBackground: (
          tint:
              TenturaChatTint.values.asNameMap()[await settingsRepository
                  .getChatTintName()] ??
              kTenturaChatBackgroundDefault.tint,
          pattern:
              TenturaChatPattern.values.asNameMap()[await settingsRepository
                  .getChatPatternName()] ??
              kTenturaChatBackgroundDefault.pattern,
        ),
      ),
    );
  }

  /// The app version for the Settings label, or `''` when it takes longer
  /// than [timeout]: on web it is a `version.json` fetch with no deadline of
  /// its own, and a stalled one held startup until the 60 s boot timeout
  /// (#878).
  @visibleForTesting
  static Future<String> appVersionOrEmpty(
    PlatformRepositoryPort platformRepository, {
    Duration timeout = kAppVersionTimeout,
  }) => platformRepository.getAppVersion().timeout(
    timeout,
    onTimeout: () => '',
  );

  SettingsCubit({
    required this._authCase,
    required this._authCubit,
    required this._accountCase,
    required this._settingsRepository,
    required UiEffectPort effects,
    SettingsState state = const SettingsState(),
  }) : _effects = effects,
       _savedFieldActivityEnabled = state.fieldActivityEnabled,
       super(state);

  final AuthCase _authCase;

  final AuthCubit _authCubit;

  final AccountCase _accountCase;

  final SettingsRepositoryPort _settingsRepository;

  final UiEffectPort _effects;

  final _fieldActivityWrites = Lock();
  bool _savedFieldActivityEnabled;
  int _fieldActivityChoice = 0;

  //
  //
  @disposeMethod
  Future<void> dispose() => close();

  //
  //
  Future<String?> tryGetCurrentAccountSeed() async =>
      _accountCase.tryGetSeedForAccount(await _authCase.getCurrentAccountId());

  //
  //
  Future<void> dismissAssistantConnectionHint() async {
    if (state.assistantConnectionHintDismissed) return;
    emit(state.copyWith(assistantConnectionHintDismissed: true));
    try {
      await _settingsRepository.setAssistantConnectionHintDismissed(true);
    } on Exception catch (error) {
      if (isClosed) return;
      emit(state.copyWith(assistantConnectionHintDismissed: false));
      _effects.emit(ShowError(error));
    }
  }

  Future<void> setThemeMode(ThemeMode themeMode) async {
    try {
      await _settingsRepository.setThemeMode(themeMode.name);
      emit(state.copyWith(themeMode: themeMode));
    } catch (e) {
      _effects.emit(ShowError(e));
    }
  }

  Future<void> setChatTint(TenturaChatTint tint) async {
    try {
      await _settingsRepository.setChatTint(tint.name);
      emit(
        state.copyWith(
          chatBackground: (tint: tint, pattern: state.chatBackground.pattern),
        ),
      );
    } catch (e) {
      _effects.emit(ShowError(e));
    }
  }

  Future<void> setChatPattern(TenturaChatPattern pattern) async {
    try {
      await _settingsRepository.setChatPattern(pattern.name);
      emit(
        state.copyWith(
          chatBackground: (tint: state.chatBackground.tint, pattern: pattern),
        ),
      );
    } catch (e) {
      _effects.emit(ShowError(e));
    }
  }

  //
  //
  Future<void> setLocalePreference(String localePreference) async {
    if (!kSupportedLocalePreferences.contains(localePreference)) {
      return;
    }
    try {
      await _settingsRepository.setLocalePreference(localePreference);
      emit(state.copyWith(localePreference: localePreference));
    } catch (e) {
      _effects.emit(ShowError(e));
    }
  }

  //
  //
  Future<void> setIntroEnabled(bool isEnabled) async {
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _settingsRepository.setIsIntroEnabled(isEnabled);
      emit(
        state.copyWith(
          introEnabled: isEnabled,
          status: const StateIsSuccess(),
        ),
      );
    } catch (e) {
      emit(state.copyWith(status: const StateIsSuccess()));
      _effects.emit(ShowError(e));
    }
  }

  //
  //
  Future<void> setFieldActivityEnabled(bool enabled) {
    final choice = ++_fieldActivityChoice;
    emit(state.copyWith(fieldActivityEnabled: enabled));
    // Keep the switch responsive while a single writer persists tap order.
    return _fieldActivityWrites.synchronized(() async {
      try {
        await _settingsRepository.setFieldActivityEnabled(enabled);
        _savedFieldActivityEnabled = enabled;
      } catch (error) {
        if (isClosed) return;
        if (choice == _fieldActivityChoice) {
          emit(
            state.copyWith(fieldActivityEnabled: _savedFieldActivityEnabled),
          );
        }
        _effects.emit(ShowError(error));
      }
    });
  }

  Future<void> signOut() => _authCubit.signOut();

  Future<void> resetLocalAuthState() => _authCubit.resetLocalAuthState();

  Future<bool> hasSeedOnlyLocalAccounts() =>
      _authCubit.hasSeedOnlyLocalAccounts();
}
