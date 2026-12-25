import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:injectable/injectable.dart';
import 'package:synchronized/synchronized.dart';

import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import '../entity/fcm_registration_info.dart';
import '../entity/fcm_test_send_result.dart';
import '../entity/last_fcm_registration.dart';
import '../entity/notification_browser.dart';
import '../entity/notification_permission_status.dart';
import '../entity/notification_permissions.dart';
import '../port/fcm_local_repository_port.dart';
import '../port/fcm_remote_repository_port.dart';
import 'package:tentura/features/notification/fcm_debug_log.dart';

@singleton
class FcmCase {
  FcmCase(
    this._fcmLocalRepository,
    this._fcmRemoteRepository,
    this._settingsRepository,
  );

  final FcmLocalRepositoryPort _fcmLocalRepository;

  final FcmRemoteRepositoryPort _fcmRemoteRepository;

  final SettingsRepositoryPort _settingsRepository;

  final _registrationLock = Lock();

  Future<bool> isPushEnabled() =>
      _settingsRepository.getPushNotificationsEnabled();

  Future<void> setPushEnabled(bool enabled) =>
      _registrationLock.synchronized(() async {
        await _settingsRepository.setPushNotificationsEnabled(enabled);
        if (!enabled) await _unregisterCurrentDevice();
      });

  /// Re-confirm registration with the server on this cadence even when the
  /// cached record still matches — our defense against the server silently
  /// losing the row (a rejected write, a credential rotation, a prune job,
  /// ...) with nothing on the client ever prompting a retry otherwise.
  static const _registrationTtl = Duration(days: 3);

  Stream<String> get onTokenRefresh => _fcmLocalRepository.onTokenRefresh;

  ///
  Future<NotificationPermissions> requestPermission() async {
    if (!await isPushEnabled()) return const NotificationPermissions();
    fcmLog('FcmCase: requestPermission');
    return _fcmLocalRepository.requestPermission();
  }

  /// For an explicit Turn on tap, which is itself the consent. Asks the system
  /// without awaiting anything first: browsers only prompt inside the gesture.
  Future<NotificationPermissions> requestPermissionInGesture() {
    fcmLog('FcmCase: requestPermission (user gesture)');
    return _fcmLocalRepository.requestPermission();
  }

  NotificationBrowser get browser => NotificationBrowser.detect(
    userAgent: _fcmLocalRepository.browserUserAgent,
    isInstalledWebApp: _fcmLocalRepository.isInstalledWebApp,
  );

  /// Current permission, read without prompting.
  Future<NotificationPermissionStatus> permissionStatus() =>
      _fcmLocalRepository.permissionStatus();

  /// Whether the person closed the in-app notification prompt on this device.
  Future<bool> isPermissionPromptDismissed() =>
      _settingsRepository.getNotificationPromptDismissed();

  Future<void> dismissPermissionPrompt() =>
      _settingsRepository.setNotificationPromptDismissed(true);

  ///
  /// Syncs the device FCM token for [accountId]. When [forceRegister] is true
  /// (e.g. [onTokenRefresh]), always posts to the server.
  Future<String?> syncTokenForAccount({
    required String accountId,
    required String platform,
    String? token,
    bool forceRegister = false,
  }) => _registrationLock.synchronized(() async {
    if (!await isPushEnabled()) return null;
    fcmLog(
      'FcmCase: syncTokenForAccount accountId=$accountId '
      'forceRegister=$forceRegister',
    );
    final resolvedToken = token ?? await _fcmLocalRepository.getToken();
    if (resolvedToken == null || resolvedToken.isEmpty) {
      fcmLog('FcmCase: no FCM token from platform');
      return null;
    }
    fcmLog('FcmCase: token ${fcmTokenFingerprint(resolvedToken)}');

    final appId = await _ensureAppId();

    if (!forceRegister) {
      final last = await _settingsRepository.getLastFcmRegistration();
      if (last != null &&
          last.matches(
            accountId: accountId,
            appId: appId,
            token: resolvedToken,
          ) &&
          !last.isStaleAt(DateTime.now(), _registrationTtl)) {
        fcmLog('FcmCase: registration unchanged, skip server call');
        return appId;
      }
    }

    fcmLog('FcmCase: calling server fcmTokenRegister');
    await _fcmRemoteRepository.registerToken(
      appId: appId,
      token: resolvedToken,
      platform: platform,
    );
    fcmLog('FcmCase: server fcmTokenRegister OK');

    await _settingsRepository.setLastFcmRegistration(
      LastFcmRegistration(
        accountId: accountId,
        appId: appId,
        token: resolvedToken,
        registeredAt: DateTime.now(),
      ),
    );
    fcmLog('FcmCase: updated LastFcmRegistration');
    return appId;
  });

  ///
  /// Best-effort: removes this device's row on the server. Must not throw.
  Future<void> unregisterCurrentDevice() =>
      _registrationLock.synchronized(_unregisterCurrentDevice);

  Future<void> _unregisterCurrentDevice() async {
    final appId = await _settingsRepository.getAppId();
    if (appId == null) {
      fcmLog('FcmCase: unregister skipped (no appId)');
      return;
    }
    try {
      fcmLog('FcmCase: fcmTokenDelete appId=$appId');
      await _fcmRemoteRepository.deleteToken(appId: appId);
      fcmLog('FcmCase: fcmTokenDelete OK');
    } catch (e, st) {
      fcmLog('FcmCase: unregister failed (ignored): $e');
      fcmLog('FcmCase: stack: $st');
    }
    await _settingsRepository.setLastFcmRegistration(null);
  }

  Future<FcmRegistrationInfo> getRegistrationInfo({
    required String accountId,
    required bool permissionGranted,
    required String platform,
  }) async {
    // A browser that cannot mint a token (permission not granted, no push
    // service) throws here; report it as "no token" so the rest of the
    // registration state still loads.
    String? token;
    try {
      if (await isPushEnabled()) token = await _fcmLocalRepository.getToken();
    } catch (e) {
      fcmLog('FcmCase: getToken failed for registration info: $e');
    }
    final appId = await _settingsRepository.getAppId();
    final last = await _settingsRepository.getLastFcmRegistration();
    final serverSynced =
        token != null &&
        token.isNotEmpty &&
        appId != null &&
        (last?.matches(
              accountId: accountId,
              appId: appId,
              token: token,
            ) ??
            false) &&
        !(last?.isStaleAt(DateTime.now(), _registrationTtl) ?? true);
    return FcmRegistrationInfo(
      token: token,
      appId: appId,
      platform: platform,
      permissionGranted: permissionGranted,
      serverSynced: serverSynced,
    );
  }

  Future<FcmTestSendResult> sendTestNotification() =>
      _fcmRemoteRepository.sendTestNotification();

  Future<String> _ensureAppId() async {
    var appId = await _settingsRepository.getAppId();
    if (appId == null) {
      appId = const Uuid().v4();
      await _settingsRepository.setAppId(appId);
      fcmLog('FcmCase: created new appId=$appId');
    } else {
      fcmLog('FcmCase: reusing appId=$appId');
    }
    return appId;
  }
}
