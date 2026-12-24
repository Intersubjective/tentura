import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import '../../features/notification/fcm_case_test.dart' show FakeSettings;

// The Chrome unit runner has no SQLite worker assets. It exercises the real
// UI and cubit; the VM run tests Drift persistence and the GraphQL wire.
SettingsRepositoryPort Function() newPushChoiceStorage() {
  final device = FakeSettings();
  return () => device;
}
