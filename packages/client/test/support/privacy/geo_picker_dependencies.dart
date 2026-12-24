import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'package:tentura/env.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/geo/data/service/google_geocoding_service.dart';
import 'package:tentura/features/geo/data/service/google_places_service.dart';

const consentTestMapsKey = 'test-maps-consent-key';

// The future controls use identifiers so the tests need not prescribe copy.
const mapsChoiceId = 'privacy-maps-and-location';
const allowMapsId = 'privacy-maps-allow';
const declineMapsId = 'privacy-maps-decline';

Finder findConsentControl(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
  description: 'consent control "$id"',
);

void registerGeoPickerDependencies() {
  const env = Env(googleMapsApiKey: consentTestMapsKey);
  final http = MockClient((request) async {
    fail('Opening the picker unexpectedly called ${request.url.host}');
  });
  GetIt.I
    ..registerSingleton<Env>(env)
    ..registerSingleton<GeoRepository>(GeoRepository(Logger('geo-consent')))
    ..registerSingleton<GooglePlacesService>(
      GooglePlacesService.withClient(env, client: http),
    )
    ..registerSingleton<GoogleGeocodingService>(
      GoogleGeocodingService.withClient(env, client: http),
    );
  addTearDown(http.close);
}
