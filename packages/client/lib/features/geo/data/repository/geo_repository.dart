import 'dart:async';

import 'package:logging/logging.dart';
import 'package:get_it/get_it.dart';
import 'package:synchronized/synchronized.dart';
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:geolocator/geolocator.dart';

import 'package:tentura/app/sentry/report_user_facing_error.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import '../service/google_maps_sdk.dart';

@Singleton(env: [Environment.dev, Environment.prod])
class GeoRepository {
  GeoRepository(this._logger);

  final Logger _logger;

  final _choiceLock = Lock();

  static String mapsKey(Env env) => resolvedGoogleMapsKey(env.googleMapsApiKey);

  Future<bool> mapsAndLocationEnabled() async =>
      await GetIt.I
          .maybeGet<SettingsRepositoryPort>()
          ?.getMapsAndLocationEnabled() ??
      false;

  Future<void> setMapsAndLocationEnabled(bool enabled) =>
      _choiceLock.synchronized(() async {
        await GetIt.I<SettingsRepositoryPort>().setMapsAndLocationEnabled(
          enabled,
        );
        if (enabled) {
          _loadMaps();
          if (!kIsWeb) unawaited(getMyCoords());
        } else {
          _myCoords = null;
          lastPickedCoordinates = null;
        }
      });

  Future<bool> prepareMaps() => _choiceLock.synchronized(() async {
    if (!await mapsAndLocationEnabled()) return false;
    _loadMaps();
    return true;
  });

  void _loadMaps() {
    if (kIsWeb) loadGoogleMapsSdk(mapsKey(GetIt.I<Env>()));
  }

  Coordinates? _myCoords;

  Coordinates? get myCoordinates => _myCoords;

  /// The last location confirmed in the picker during this app session.
  Coordinates? lastPickedCoordinates;

  @PostConstruct()
  void init() {
    // Web: skip eager geolocation — geolocator_web checkPermission() calls
    // navigator.permissions.query which throws Illegal invocation in Chrome.
    if (kIsWeb) return;
    unawaited(getMyCoords());
  }

  Future<Coordinates?> getMyCoords({
    Duration timeLimit = const Duration(seconds: 30),
  }) async {
    if (!await mapsAndLocationEnabled()) return null;
    if (_myCoords != null) return _myCoords;

    if (await _checkLocationPermission()) {
      try {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy: LocationAccuracy.lowest,
            timeLimit: timeLimit,
          ),
        );
        if (!await mapsAndLocationEnabled()) return null;
        return _myCoords = Coordinates(
          lat: position.latitude,
          long: position.longitude,
        );
      } catch (e) {
        _logger.warning('Failed to read current location: $e');
        reportUserFacingError(e);
      }
    }
    return null;
  }

  Future<bool> _checkLocationPermission() async {
    if (await Geolocator.isLocationServiceEnabled()) {
      if (kIsWeb) {
        // geolocator_web routes checkPermission() through permissions.query,
        // which throws TypeError: Illegal invocation in Chrome (js_interop).
        // Browser geolocation permission is resolved by getCurrentPosition().
        return true;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        return true;
      }

      if (!await mapsAndLocationEnabled()) return false;
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        return true;
      }
    }
    return false;
  }
}
