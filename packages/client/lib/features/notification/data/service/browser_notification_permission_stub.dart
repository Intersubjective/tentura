import '../../domain/entity/notification_permission_status.dart';

Future<bool> requestBrowserNotificationPermission() async => false;

/// Always null on non-web platforms: ask the plugin instead.
NotificationPermissionStatus? browserNotificationPermissionStatus() => null;
