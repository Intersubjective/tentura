import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

RecordingGeolocator installRecordingGeolocator() {
  final previous = GeolocatorPlatform.instance;
  final platform = RecordingGeolocator();
  GeolocatorPlatform.instance = platform;
  addTearDown(() => GeolocatorPlatform.instance = previous);
  return platform;
}

class RecordingGeolocator extends GeolocatorPlatform {
  final calls = <String>[];

  @override
  Future<bool> isLocationServiceEnabled() async {
    calls.add('isLocationServiceEnabled');
    return true;
  }

  @override
  Future<LocationPermission> checkPermission() async {
    calls.add('checkPermission');
    return LocationPermission.denied;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    calls.add('requestPermission');
    return LocationPermission.whileInUse;
  }

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    calls.add('getCurrentPosition');
    return Position(
      latitude: 50,
      longitude: 8,
      timestamp: DateTime.utc(2026),
      accuracy: 10,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}
