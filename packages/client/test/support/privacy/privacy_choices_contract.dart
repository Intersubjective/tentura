import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

Future<bool> readMapsChoice(SettingsRepositoryPort repository) =>
    repository.getMapsAndLocationEnabled();

Future<bool> readPushChoice(SettingsRepositoryPort repository) =>
    repository.getPushNotificationsEnabled();

Future<void> enablePrivacyChoices(SettingsRepositoryPort repository) async {
  await repository.setMapsAndLocationEnabled(true);
  await repository.setPushNotificationsEnabled(true);
}
