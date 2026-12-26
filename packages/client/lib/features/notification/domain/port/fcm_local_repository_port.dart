import 'dart:async';

import '../entity/notification_permission_status.dart';
import '../entity/notification_permissions.dart';

abstract class FcmLocalRepositoryPort {
  Stream<String> get onTokenRefresh;

  /// The browser's user agent; null outside a web build.
  String? get browserUserAgent;

  /// Opened from the Home Screen or installed, not in a browser tab.
  bool get isInstalledWebApp;

  Future<String?> getToken();

  Future<NotificationPermissions> requestPermission();

  /// Reads the current permission without showing any system prompt.
  Future<NotificationPermissionStatus> permissionStatus();
}
