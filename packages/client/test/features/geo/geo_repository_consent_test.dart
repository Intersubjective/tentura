import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/features/geo/data/repository/geo_repository.dart';

import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import '../../support/privacy/recording_geolocator.dart';
import '../notification/fcm_case_test.dart' show FakeSettings;

void main() {
  test('native location startup leaves coordinates unset before opt-in', () {
    final settings = FakeSettings();
    expect(settings.mapsAndLocationEnabled, isFalse);
    GetIt.I.registerSingleton<SettingsRepositoryPort>(settings);
    addTearDown(() => GetIt.I.unregister<SettingsRepositoryPort>());
    final platform = installRecordingGeolocator();
    fakeAsync((clock) {
      final repository = GeoRepository(Logger('geo-consent'))..init();
      clock.flushMicrotasks();

      expect(
        {
          'location calls': platform.calls,
          'coordinates': repository.myCoordinates,
        },
        {'location calls': <String>[], 'coordinates': null},
      );
    });
  });
}
