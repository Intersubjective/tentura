import 'dart:convert';

import 'package:injectable/injectable.dart';

import 'package:tentura/data/database/database.dart';
import 'package:tentura/features/notification/domain/entity/last_fcm_registration.dart';
import 'package:tentura/features/notification/domain/entity/notification_offer_history.dart';

import '../../domain/port/settings_repository_port.dart';

@Singleton(
  as: SettingsRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class SettingsRepository implements SettingsRepositoryPort {
  SettingsRepository(this._database);

  final Database _database;

  ///
  /// Application Id for instance
  ///
  @override
  Future<String?> getAppId() => _database.managers.settings
      .filter((f) => f.key.equals(_kAppIdKey))
      .getSingleOrNull()
      .then((v) => v?.valueText);

  //
  //
  @override
  Future<void> setAppId(String value) => _database.managers.settings.create(
    (o) => o(
      key: _kAppIdKey,
      valueText: Value(value),
    ),
    mode: InsertMode.insertOrReplace,
    onConflict: DoUpdate(
      (_) => SettingsCompanion(
        valueText: Value(value),
      ),
    ),
  );

  @override
  Future<LastFcmRegistration?> getLastFcmRegistration() async {
    final raw = await _database.managers.settings
        .filter((f) => f.key.equals(_kLastFcmRegistrationKey))
        .getSingleOrNull()
        .then((v) => v?.valueText);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final registeredAtMs = map['registeredAtMs'] as int?;
    return LastFcmRegistration(
      accountId: map['accountId']! as String,
      appId: map['appId']! as String,
      token: map['token']! as String,
      // Absent for records written before this field existed — leave null
      // so LastFcmRegistration.isStaleAt treats them as maximally stale.
      registeredAt: registeredAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(registeredAtMs),
    );
  }

  @override
  Future<void> setLastFcmRegistration(LastFcmRegistration? value) async {
    if (value == null) {
      await _database.managers.settings
          .filter((f) => f.key.equals(_kLastFcmRegistrationKey))
          .delete();
      return;
    }
    final encoded = jsonEncode({
      'accountId': value.accountId,
      'appId': value.appId,
      'token': value.token,
      'registeredAtMs': value.registeredAt?.millisecondsSinceEpoch,
    });
    await _database.managers.settings.create(
      (o) => o(
        key: _kLastFcmRegistrationKey,
        valueText: Value(encoded),
      ),
      mode: InsertMode.insertOrReplace,
      onConflict: DoUpdate(
        (_) => SettingsCompanion(
          valueText: Value(encoded),
        ),
      ),
    );
  }

  ///
  /// Intro
  ///
  @override
  Future<bool?> getIsIntroEnabled() => _database.managers.settings
      .filter((f) => f.key.equals(_kIsIntroEnabledKey))
      .getSingleOrNull()
      .then((v) => v?.valueBool);

  //
  //
  @override
  Future<void> setIsIntroEnabled(bool value) =>
      _database.managers.settings.create(
        (o) => o(
          key: _kIsIntroEnabledKey,
          valueBool: Value(value),
        ),
        mode: InsertMode.insertOrReplace,
        onConflict: DoUpdate(
          (_) => SettingsCompanion(
            valueBool: Value(value),
          ),
        ),
      );

  @override
  Future<bool?> getFieldActivityEnabled() => _database.managers.settings
      .filter((f) => f.key.equals(_kFieldActivityEnabledKey))
      .getSingleOrNull()
      .then((v) => v?.valueBool);

  @override
  Future<void> setFieldActivityEnabled(bool value) =>
      _writeDeviceFlag(_kFieldActivityEnabledKey, value);

  ///
  /// Theme
  ///
  @override
  Future<String?> getThemeModeName() => _database.managers.settings
      .filter((f) => f.key.equals(_kThemeModeKey))
      .getSingleOrNull()
      .then((v) => v?.valueText);

  //
  //
  @override
  Future<void> setThemeMode(String value) => _database.managers.settings.create(
    (o) => o(
      key: _kThemeModeKey,
      valueText: Value(value),
    ),
    mode: InsertMode.insertOrReplace,
    onConflict: DoUpdate(
      (_) => SettingsCompanion(
        valueText: Value(value),
      ),
    ),
  );

  ///
  /// Chat background
  ///
  @override
  Future<String?> getChatTintName() => _readDeviceText(_kChatTintKey);

  @override
  Future<void> setChatTint(String value) =>
      _writeDeviceText(_kChatTintKey, value);

  @override
  Future<String?> getChatPatternName() => _readDeviceText(_kChatPatternKey);

  @override
  Future<void> setChatPattern(String value) =>
      _writeDeviceText(_kChatPatternKey, value);

  ///
  /// Locale
  ///
  @override
  Future<String?> getLocalePreference() => _database.managers.settings
      .filter((f) => f.key.equals(_kLocalePreferenceKey))
      .getSingleOrNull()
      .then((v) => v?.valueText);

  //
  //
  @override
  Future<void> setLocalePreference(String value) =>
      _database.managers.settings.create(
        (o) => o(
          key: _kLocalePreferenceKey,
          valueText: Value(value),
        ),
        mode: InsertMode.insertOrReplace,
        onConflict: DoUpdate(
          (_) => SettingsCompanion(
            valueText: Value(value),
          ),
        ),
      );

  ///
  /// In-app notification permission prompt
  ///
  @override
  Future<bool> getNotificationPromptDismissed() =>
      _readDeviceFlag(_kNotificationPromptDismissedKey);

  @override
  Future<void> setNotificationPromptDismissed(bool value) =>
      _writeDeviceFlag(_kNotificationPromptDismissedKey, value);

  @override
  Future<NotificationOfferHistory> getNotificationOfferHistory(
    String accountId,
  ) async {
    final raw = await _database.managers.settings
        .filter((f) => f.key.equals('$_kNotificationOffersKey:$accountId'))
        .getSingleOrNull()
        .then((v) => v?.valueText);
    if (raw == null) return const NotificationOfferHistory();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final snoozedAtMs = map['snoozedAtMs'] as int?;
    return NotificationOfferHistory(
      sessions: map['sessions']! as int,
      offers: map['offers']! as int,
      usedTriggers: {
        for (final name in map['usedTriggers']! as List<dynamic>)
          NotificationOfferTrigger.values.byName(name as String),
      },
      snoozedAt: snoozedAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(snoozedAtMs),
    );
  }

  @override
  Future<void> setNotificationOfferHistory(
    String accountId,
    NotificationOfferHistory value,
  ) => _database
      .into(_database.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: '$_kNotificationOffersKey:$accountId',
          valueText: Value(
            jsonEncode({
              'sessions': value.sessions,
              'offers': value.offers,
              'usedTriggers': [for (final t in value.usedTriggers) t.name],
              'snoozedAtMs': value.snoozedAt?.millisecondsSinceEpoch,
            }),
          ),
        ),
      );

  @override
  Future<bool> getAssistantConnectionHintDismissed() =>
      _readDeviceFlag(_kAssistantConnectionHintDismissedKey);

  @override
  Future<void> setAssistantConnectionHintDismissed(bool value) =>
      _writeDeviceFlag(_kAssistantConnectionHintDismissedKey, value);

  @override
  Future<bool> getForwardAvatarHintDismissed() =>
      _readDeviceFlag(_kForwardAvatarHintDismissedKey);

  @override
  Future<void> setForwardAvatarHintDismissed(bool value) =>
      _writeDeviceFlag(_kForwardAvatarHintDismissedKey, value);

  @override
  Future<bool> getMapsAndLocationEnabled() =>
      _readDeviceFlag('mapsAndLocationEnabled');

  @override
  Future<void> setMapsAndLocationEnabled(bool value) =>
      _writeDeviceFlag('mapsAndLocationEnabled', value);

  @override
  Future<bool> getPushNotificationsEnabled() =>
      _readDeviceFlag('pushNotificationsEnabled');

  @override
  Future<void> setPushNotificationsEnabled(bool value) =>
      _writeDeviceFlag('pushNotificationsEnabled', value);

  Future<String?> _readDeviceText(String key) async {
    final row = await (_database.select(
      _database.settings,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.valueText;
  }

  Future<void> _writeDeviceText(String key, String value) async {
    await _database
        .into(_database.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: key, valueText: Value(value)),
        );
  }

  Future<bool> _readDeviceFlag(String key) async {
    final row = await (_database.select(
      _database.settings,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.valueBool ?? false;
  }

  Future<void> _writeDeviceFlag(String key, bool value) async {
    await _database
        .into(_database.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: key, valueBool: Value(value)),
        );
  }

  static const _kAppIdKey = 'appId';
  static const _kLastFcmRegistrationKey = 'lastFcmRegistration';
  static const _kThemeModeKey = 'themeMode';
  static const _kChatTintKey = 'chatTint';
  static const _kChatPatternKey = 'chatPattern';
  static const _kLocalePreferenceKey = 'localePreference';
  static const _kIsIntroEnabledKey = 'isIntroEnabled';
  static const _kFieldActivityEnabledKey = 'fieldActivityEnabled';
  static const _kNotificationPromptDismissedKey = 'notificationPromptDismissed';
  static const _kNotificationOffersKey = 'notificationOffers';
  static const _kAssistantConnectionHintDismissedKey =
      'assistantConnectionHintDismissed';
  static const _kForwardAvatarHintDismissedKey = 'forwardAvatarHintDismissed';
}
