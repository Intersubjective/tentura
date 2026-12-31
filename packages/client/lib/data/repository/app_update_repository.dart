import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:pub_semver/pub_semver.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/data/service/web_app_version.dart';

/// Exposes app-update signals from the remote API layer without pulling
/// [RemoteApiService] into UI cubits.
@Singleton(env: [Environment.dev, Environment.prod])
class AppUpdateRepository {
  AppUpdateRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  Stream<void> get upgradeRequired => _remoteApiService.upgradeRequired;

  Stream<String> get minClientVersionStream =>
      _remoteApiService.minClientVersionStream;

  Future<Version?> readDeployedWebVersion() => getDeployedWebAppVersion();
}
