import 'package:injectable/injectable.dart';

import 'package:tentura/app/platform/platform_info.dart' as platform;

import '../../domain/entity/notification_permission_status.dart';
import '../../domain/entity/notification_permissions.dart';
import '../../domain/port/fcm_local_repository_port.dart';
import '../service/fcm_service.dart';

@Singleton(
  as: FcmLocalRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class FcmLocalRepository implements FcmLocalRepositoryPort {
  FcmLocalRepository(this._fcmService);

  final FcmService _fcmService;

  @override
  Stream<String> get onTokenRefresh => _fcmService.onTokenRefresh;

  //
  @override
  String? get browserUserAgent => platform.browserUserAgent;

  @override
  bool get isInstalledWebApp => platform.isInstalledWebApp;

  //
  @override
  Future<String?> getToken() => _fcmService.getToken();

  //
  @override
  Future<NotificationPermissions> requestPermission() =>
      _fcmService.requestPermission();

  //
  @override
  Future<NotificationPermissionStatus> permissionStatus() =>
      _fcmService.permissionStatus();
}
