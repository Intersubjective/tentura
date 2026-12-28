import 'package:tentura/features/notification/domain/entity/last_fcm_registration.dart';
import 'package:tentura/features/notification/domain/entity/notification_offer_history.dart';

/// Drift-backed settings (implemented by `SettingsRepository`).
abstract class SettingsRepositoryPort {
  Future<bool> getMapsAndLocationEnabled();

  Future<void> setMapsAndLocationEnabled(bool value);

  Future<bool> getPushNotificationsEnabled();

  Future<void> setPushNotificationsEnabled(bool value);

  Future<String?> getAppId();

  Future<void> setAppId(String value);

  Future<LastFcmRegistration?> getLastFcmRegistration();

  Future<void> setLastFcmRegistration(LastFcmRegistration? value);

  Future<bool?> getIsIntroEnabled();

  Future<void> setIsIntroEnabled(bool value);

  /// Device preference; null means Field activity is on by default.
  Future<bool?> getFieldActivityEnabled();

  Future<void> setFieldActivityEnabled(bool value);

  Future<String?> getThemeModeName();

  Future<void> setThemeMode(String value);

  Future<String?> getChatTintName();

  Future<void> setChatTint(String value);

  Future<String?> getChatPatternName();

  Future<void> setChatPattern(String value);

  Future<String?> getLocalePreference();

  Future<void> setLocalePreference(String value);

  /// Whether the person closed the in-app "turn on notifications" banner on
  /// this device.
  Future<bool> getNotificationPromptDismissed();

  Future<void> setNotificationPromptDismissed(bool value);

  Future<NotificationOfferHistory> getNotificationOfferHistory(
    String accountId,
  );

  Future<void> setNotificationOfferHistory(
    String accountId,
    NotificationOfferHistory value,
  );

  Future<bool> getAssistantConnectionHintDismissed();

  Future<void> setAssistantConnectionHintDismissed(bool value);

  /// Whether this device has shown that a photo in the forward picker opens
  /// the profile.
  Future<bool> getForwardAvatarHintDismissed();

  Future<void> setForwardAvatarHintDismissed(bool value);
}
