import 'package:get_it/get_it.dart';

import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../data/repository/notification_settings_repository.dart';
import '../../domain/entity/notification_settings.dart';
import 'notification_settings_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'notification_settings_state.dart';

class NotificationSettingsCubit extends Cubit<NotificationSettingsState> {
  NotificationSettingsCubit({
    NotificationSettingsRepository? repository,
    UiEffectPort? effects,
  }) : _repository = repository ?? GetIt.I<NotificationSettingsRepository>(),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(NotificationSettingsState());

  final NotificationSettingsRepository _repository;
  final UiEffectPort _effects;

  void _emitSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  Future<void> fetch() async {
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      final settings = await _repository.fetch();
      emit(state.copyWith(settings: settings, status: const StateIsSuccess()));
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> setChannelCategory({
    required NotificationSettingsCategory category,
    required bool email,
    required bool enabled,
  }) {
    final current = email
        ? state.settings.emailCategories
        : state.settings.pushCategories;
    final next = {...current};
    if (enabled) {
      next.add(category);
    } else {
      next.remove(category);
    }
    return _persist(
      email
          ? state.settings.copyWith(emailCategories: next)
          : state.settings.copyWith(pushCategories: next),
    );
  }

  Future<void> setDigest(NotificationDigestCadence cadence) =>
      _persist(state.settings.copyWith(emailDigest: cadence));

  Future<void> setStatementReviewDigest(bool value) =>
      _persist(state.settings.copyWith(statementReviewDigest: value));

  Future<void> setLockScreenSafe(bool value) =>
      _persist(state.settings.copyWith(lockScreenSafe: value));

  Future<void> setInAppClass({
    required InAppNotificationClass value,
    required bool muted,
  }) {
    final next = {...state.settings.mutedInAppEventClasses};
    if (muted) {
      next.add(value);
    } else {
      next.remove(value);
    }
    return _persist(state.settings.copyWith(mutedInAppEventClasses: next));
  }

  Future<void> setQuietHours({
    required int startMinute,
    required int endMinute,
  }) => _persist(
    state.settings.copyWith(
      quietHoursStart: startMinute,
      quietHoursEnd: endMinute,
      // UTC offset (minutes) the server adds to derive the account's local
      // time for quiet-hours / digest scheduling.
      tzOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
    ),
  );

  Future<void> clearQuietHours() => _persist(
    state.settings.copyWith(clearQuietHours: true),
    clearQuietHours: true,
  );

  Future<void> snoozeFor(Duration duration) => _persist(
    state.settings.copyWith(snoozeUntil: DateTime.now().add(duration)),
  );

  Future<void> clearSnooze() =>
      _persist(state.settings.copyWith(clearSnooze: true), clearSnooze: true);

  Future<void> _persist(
    NotificationSettings optimistic, {
    bool clearQuietHours = false,
    bool clearSnooze = false,
  }) async {
    final previous = state.settings;
    emit(state.copyWith(settings: optimistic, status: const StateIsSuccess()));
    try {
      final saved = await _repository.update(
        optimistic,
        clearQuietHours: clearQuietHours,
        clearSnooze: clearSnooze,
      );
      emit(state.copyWith(settings: saved));
    } catch (e) {
      // Revert on failure.
      emit(state.copyWith(settings: previous));
      _emitSnackError(e);
    }
  }
}
