import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../../domain/entity/notification_permission_status.dart';

Future<bool> requestBrowserNotificationPermission() async =>
    (await web.Notification.requestPermission().toDart).toDart == 'granted';

/// The browser's `Notification.permission`, read without prompting.
///
/// Safari outside a home-screen PWA has no `Notification` global at all, so
/// check before touching it.
NotificationPermissionStatus browserNotificationPermissionStatus() {
  if (!globalContext.has('Notification')) {
    return NotificationPermissionStatus.unsupported;
  }
  return switch (web.Notification.permission) {
    'granted' => NotificationPermissionStatus.granted,
    'denied' => NotificationPermissionStatus.denied,
    _ => NotificationPermissionStatus.notDetermined,
  };
}
