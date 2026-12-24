import 'package:logging/logging.dart';
import 'package:injectable/injectable.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/env.dart';
import 'package:tentura/data/service/firebase_client_config.dart';
import 'package:tentura/data/service/firebase_service.dart';
import 'package:tentura/data/service/service_base.dart';

import '../../domain/entity/notification_permission_status.dart';
import '../../domain/entity/notification_permissions.dart';
import '../../fcm_debug_log.dart';
import 'browser_notification_permission.dart';

@singleton
abstract interface class FcmService {
  @factoryMethod
  factory FcmService.create({
    required Env env,
    required Logger logger,
    required FirebaseService firebase,
  }) {
    logFirebaseClientConfig(env);
    if (!isFirebaseClientConfigValid(env)) {
      logger.info('Firebase Messaging configured with fake service');
      fcmLog(
        'FcmService: using fake — ${firebaseClientConfigIssue(env) ?? 'FB_API_KEY empty'}',
      );
      return const _FcmServiceFake();
    }
    if (!firebase.canInitialize) {
      return const _FcmServiceFake();
    }
    fcmLog('FcmService: real Firebase Messaging');
    return _FirebaseFcmService._(
      env: env,
      logger: logger,
      firebase: firebase,
    );
  }

  Stream<String> get onTokenRefresh;

  Future<NotificationPermissions> requestPermission();

  Future<NotificationPermissionStatus> permissionStatus();

  Future<String?> getToken();
}

final class _FirebaseFcmService extends ServiceBase implements FcmService {
  const _FirebaseFcmService._({
    required super.env,
    required super.logger,
    required this.firebase,
  });

  final FirebaseService firebase;

  @override
  Stream<String> get onTokenRefresh => firebase.initializationChanges.switchMap(
    (ready) {
      if (!ready) return const Stream<String>.empty();
      return FirebaseMessaging.instance.onTokenRefresh;
    },
  );

  //
  //
  @override
  Future<NotificationPermissions> requestPermission() async {
    fcmLog('FcmService: requestPermission (Firebase)');
    try {
      final browserStatus = browserNotificationPermissionStatus();
      if (browserStatus != null) {
        final authorized = switch (browserStatus) {
          NotificationPermissionStatus.granted => true,
          NotificationPermissionStatus.notDetermined =>
            await requestBrowserNotificationPermission(),
          _ => false,
        };
        return NotificationPermissions(
          authorized: authorized && await firebase.ensureInitialized(),
        );
      }
      if (!await firebase.ensureInitialized()) {
        return const NotificationPermissions();
      }
      final settings = await FirebaseMessaging.instance.requestPermission(
        provisional: true,
      );
      final status = settings.authorizationStatus;
      return NotificationPermissions(
        authorized:
            status == AuthorizationStatus.authorized ||
            status == AuthorizationStatus.provisional,
      );
    } on Object catch (e, st) {
      if (_isUnsupportedBrowserMessaging(e)) {
        logger.fine('FCM requestPermission unsupported browser', e, st);
        fcmLog('FcmService: requestPermission unsupported-browser → denied');
      } else {
        // Any other plugin error reads as "not authorized" too: callers
        // (account-change sync, Settings → Debug) must not crash on it (#607).
        logger.warning('FCM requestPermission failed', e, st);
        fcmLog('FcmService: requestPermission failed → denied: $e');
      }
      return const NotificationPermissions();
    }
  }

  //
  //
  /// Current permission, without showing a prompt. On web this reads the
  /// browser's own `Notification.permission` (see [requestPermission] for why
  /// the plugin's answer isn't trusted there).
  @override
  Future<NotificationPermissionStatus> permissionStatus() async {
    try {
      final browserStatus = browserNotificationPermissionStatus();
      if (browserStatus != null) {
        if (browserStatus == NotificationPermissionStatus.unsupported ||
            (firebase.isInitialized &&
                !await FirebaseMessaging.instance.isSupported())) {
          return NotificationPermissionStatus.unsupported;
        }
        return browserStatus;
      }
      if (!firebase.isInitialized) {
        return NotificationPermissionStatus.notDetermined;
      }
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      return switch (settings.authorizationStatus) {
        AuthorizationStatus.authorized ||
        AuthorizationStatus.provisional => NotificationPermissionStatus.granted,
        AuthorizationStatus.denied => NotificationPermissionStatus.denied,
        AuthorizationStatus.notDetermined =>
          NotificationPermissionStatus.notDetermined,
      };
    } on Object catch (e, st) {
      if (!_isUnsupportedBrowserMessaging(e)) rethrow;
      logger.fine('FCM permissionStatus unsupported browser', e, st);
      return NotificationPermissionStatus.unsupported;
    }
  }

  //
  //
  @override
  Future<String?> getToken() async {
    fcmLog(
      'FcmService: getToken vapidKeyLen=${env.firebaseVapidKey.length}',
    );
    try {
      if (!firebase.isInitialized) return null;
      final token = await FirebaseMessaging.instance.getToken(
        vapidKey: env.firebaseVapidKey,
      );
      fcmLog('FcmService: getToken result ${fcmTokenFingerprint(token)}');
      return token;
    } on Object catch (e, st) {
      if (!_isUnsupportedBrowserMessaging(e)) rethrow;
      logger.fine('FCM getToken unsupported browser', e, st);
      fcmLog('FcmService: getToken unsupported-browser → null');
      return null;
    }
  }
}

bool _isUnsupportedBrowserMessaging(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('messaging/unsupported-browser') ||
      text.contains("doesn't support the api's required to use the firebase");
}

final class _FcmServiceFake implements FcmService {
  const _FcmServiceFake();

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<String?> getToken() {
    fcmLog('FcmService: fake getToken → null');
    return Future.value();
  }

  /// No Firebase config means no push: nothing worth asking permission for.
  @override
  Future<NotificationPermissionStatus> permissionStatus() =>
      Future.value(NotificationPermissionStatus.unsupported);

  @override
  Future<NotificationPermissions> requestPermission() {
    fcmLog(
      'FcmService: fake requestPermission → authorized=false '
      '(set FB_API_KEY / other FB_* dart-defines)',
    );
    return Future.value(
      const NotificationPermissions(),
    );
  }
}
