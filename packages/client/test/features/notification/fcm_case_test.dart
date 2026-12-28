import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/notification/domain/entity/fcm_test_send_result.dart';
import 'package:tentura/features/notification/domain/entity/last_fcm_registration.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/entity/notification_permissions.dart';
import 'package:tentura/features/notification/domain/exception.dart';
import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/domain/port/fcm_remote_repository_port.dart';
import 'package:tentura/features/notification/domain/use_case/fcm_case.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/notification/domain/entity/notification_offer_history.dart';

void main() {
  late FakeFcmLocal local;
  late FakeFcmRemote remote;
  late FakeSettings settings;
  late FcmCase case_;

  const accountA = 'Uaaa';
  const accountB = 'Ubbb';
  const appId = 'app-1';
  const tokenT = 'token-T';
  const tokenNew = 'token-new';

  setUp(() {
    local = FakeFcmLocal();
    remote = FakeFcmRemote();
    settings = FakeSettings(appId: appId, pushNotificationsEnabled: true);
    case_ = FcmCase(local, remote, settings);
  });

  group('syncTokenForAccount', () {
    test('skips server when accountId, appId, and token unchanged', () async {
      await settings.setLastFcmRegistration(
        LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
          registeredAt: DateTime.now(),
        ),
      );
      local.token = tokenT;

      final result = await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
      );

      expect(result, appId);
      expect(remote.registerCalls, 0);
    });

    test('registers when matching record is older than the TTL', () async {
      await settings.setLastFcmRegistration(
        LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
          registeredAt: DateTime.now().subtract(const Duration(days: 30)),
        ),
      );
      local.token = tokenT;

      await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
      );

      expect(remote.registerCalls, 1);
    });

    test('registers when matching record predates the registeredAt field '
        '(null is treated as maximally stale)', () async {
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );
      local.token = tokenT;

      await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
      );

      expect(remote.registerCalls, 1);
    });

    test('registers when accountId changes but token is the same', () async {
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );
      local.token = tokenT;

      await case_.syncTokenForAccount(
        accountId: accountB,
        platform: 'web',
      );

      expect(remote.registerCalls, 1);
      expect(remote.lastRegister?.token, tokenT);
      expect(remote.lastRegister?.appId, appId);
    });

    test(
      'registers when token changes but accountId and appId are the same',
      () async {
        await settings.setLastFcmRegistration(
          const LastFcmRegistration(
            accountId: accountA,
            appId: appId,
            token: tokenT,
          ),
        );
        local.token = tokenNew;

        await case_.syncTokenForAccount(
          accountId: accountA,
          platform: 'web',
        );

        expect(remote.registerCalls, 1);
        expect(remote.lastRegister?.token, tokenNew);
        final last = await settings.getLastFcmRegistration();
        expect(last?.token, tokenNew);
      },
    );

    test('forceRegister always calls server', () async {
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );
      local.token = tokenT;

      await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
        forceRegister: true,
      );

      expect(remote.registerCalls, 1);
    });

    test('returns null without server call when token is missing', () async {
      local.token = null;

      final result = await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
      );

      expect(result, isNull);
      expect(remote.registerCalls, 0);
      expect(local.getTokenCalls, 1);
    });

    test('returns null without server call when token is empty', () async {
      local.token = '';

      final result = await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
      );

      expect(result, isNull);
      expect(remote.registerCalls, 0);
    });

    test('creates and persists appId when none exists', () async {
      settings = FakeSettings(pushNotificationsEnabled: true);
      case_ = FcmCase(local, remote, settings);
      local.token = tokenT;

      final result = await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'android',
      );

      expect(result, isNotNull);
      expect(settings.setAppIdCalls, 1);
      expect(await settings.getAppId(), result);
      expect(remote.registerCalls, 1);
      expect(remote.lastRegister?.appId, result);
    });

    test('uses explicit token without fetching from platform', () async {
      local.token = 'platform-token';

      await case_.syncTokenForAccount(
        accountId: accountA,
        platform: 'web',
        token: tokenT,
      );

      expect(local.getTokenCalls, 0);
      expect(remote.lastRegister?.token, tokenT);
    });

    test(
      'persists triple-key registration after successful register',
      () async {
        local.token = tokenT;
        final before = DateTime.now();

        await case_.syncTokenForAccount(
          accountId: accountA,
          platform: 'ios',
        );

        final last = await settings.getLastFcmRegistration();
        expect(last?.accountId, accountA);
        expect(last?.appId, appId);
        expect(last?.token, tokenT);
        expect(
          last?.registeredAt?.isBefore(before),
          isNot(isTrue),
          reason: 'registeredAt should be stamped at registration time',
        );
      },
    );

    test('does not persist last registration when server rejects, '
        'so a later sync retries instead of sticking as "synced"', () async {
      remote.registerThrows = const FcmRegistrationRejectedException();
      local.token = tokenT;

      await expectLater(
        case_.syncTokenForAccount(accountId: accountA, platform: 'web'),
        throwsA(isA<FcmRegistrationRejectedException>()),
      );
      expect(await settings.getLastFcmRegistration(), isNull);

      remote.registerThrows = null;
      await case_.syncTokenForAccount(accountId: accountA, platform: 'web');

      expect(remote.registerCalls, 2);
      expect(await settings.getLastFcmRegistration(), isNotNull);
    });
  });

  group('unregisterCurrentDevice', () {
    test('clears last registration and deletes on server', () async {
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );

      await case_.unregisterCurrentDevice();

      expect(remote.deleteCalls, 1);
      expect(remote.lastDeleteAppId, appId);
      expect(await settings.getLastFcmRegistration(), isNull);
    });

    test('skips server delete when appId is missing', () async {
      settings = FakeSettings(pushNotificationsEnabled: true);
      case_ = FcmCase(local, remote, settings);
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );

      await case_.unregisterCurrentDevice();

      expect(remote.deleteCalls, 0);
      expect(await settings.getLastFcmRegistration(), isNotNull);
    });

    test('swallows delete errors and still clears last registration', () async {
      remote.deleteThrows = StateError('network down');
      await settings.setLastFcmRegistration(
        const LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
        ),
      );

      await expectLater(case_.unregisterCurrentDevice(), completes);

      expect(remote.deleteCalls, 1);
      expect(await settings.getLastFcmRegistration(), isNull);
    });
  });

  group('local passthrough', () {
    test('onTokenRefresh forwards local stream', () async {
      final controller = StreamController<String>();
      local.onTokenRefreshOverride = controller.stream;

      expectLater(case_.onTokenRefresh, emits('refreshed-token'));
      controller.add('refreshed-token');
      await controller.close();
    });

    test('requestPermission forwards to local repository', () async {
      local.permissionResult = const NotificationPermissions(authorized: false);

      final permissions = await case_.requestPermission();

      expect(permissions.authorized, isFalse);
      expect(local.requestPermissionCalls, 1);
    });
  });
  group('getRegistrationInfo', () {
    test('reports serverSynced when last registration matches', () async {
      local.token = tokenT;
      await settings.setLastFcmRegistration(
        LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
          registeredAt: DateTime.now(),
        ),
      );

      final info = await case_.getRegistrationInfo(
        accountId: accountA,
        permissionGranted: true,
        platform: 'web',
      );

      expect(info.token, tokenT);
      expect(info.appId, appId);
      expect(info.platform, 'web');
      expect(info.permissionGranted, isTrue);
      expect(info.serverSynced, isTrue);
    });

    test('reports not synced when token missing', () async {
      local.token = null;

      final info = await case_.getRegistrationInfo(
        accountId: accountA,
        permissionGranted: false,
        platform: 'android',
      );

      expect(info.token, isNull);
      expect(info.serverSynced, isFalse);
    });

    test('reports not synced when matching record is stale', () async {
      local.token = tokenT;
      await settings.setLastFcmRegistration(
        LastFcmRegistration(
          accountId: accountA,
          appId: appId,
          token: tokenT,
          registeredAt: DateTime.now().subtract(const Duration(days: 30)),
        ),
      );

      final info = await case_.getRegistrationInfo(
        accountId: accountA,
        permissionGranted: true,
        platform: 'web',
      );

      expect(info.serverSynced, isFalse);
    });
  });
}

class FakeFcmLocal implements FcmLocalRepositoryPort {
  /// The browser's user agent; null outside a web build.
  @override
  String? browserUserAgent;

  /// Opened from the Home Screen or installed, not in a browser tab.
  @override
  bool isInstalledWebApp = false;

  String? token;
  int getTokenCalls = 0;
  int requestPermissionCalls = 0;

  /// Thrown by [requestPermission] when set (a plugin error).
  Object? requestPermissionError;
  NotificationPermissions permissionResult = const NotificationPermissions(
    authorized: true,
  );
  Stream<String>? onTokenRefreshOverride;

  @override
  Stream<String> get onTokenRefresh =>
      onTokenRefreshOverride ?? const Stream.empty();

  @override
  Future<String?> getToken() async {
    getTokenCalls++;
    return token;
  }

  @override
  Future<NotificationPermissions> requestPermission() async {
    requestPermissionCalls++;
    if (requestPermissionError case final error?) throw error;
    if (permissionAfterRequest != null) {
      status = permissionAfterRequest!;
    }
    return permissionResult;
  }

  /// What [permissionStatus] reads; granted keeps the older tests' path.
  NotificationPermissionStatus status = NotificationPermissionStatus.granted;

  /// When set, [requestPermission] moves [status] here (the person answered
  /// the system prompt).
  NotificationPermissionStatus? permissionAfterRequest;

  @override
  Future<NotificationPermissionStatus> permissionStatus() async => status;
}

class FakeFcmRemote implements FcmRemoteRepositoryPort {
  int registerCalls = 0;
  int deleteCalls = 0;
  Object? deleteThrows;
  Object? registerThrows;
  ({String appId, String token, String platform})? lastRegister;
  String? lastDeleteAppId;

  @override
  Future<void> registerToken({
    required String appId,
    required String token,
    required String platform,
  }) async {
    registerCalls++;
    lastRegister = (appId: appId, token: token, platform: platform);
    if (registerThrows != null) {
      throw registerThrows!;
    }
  }

  @override
  Future<void> deleteToken({required String appId}) async {
    deleteCalls++;
    lastDeleteAppId = appId;
    if (deleteThrows != null) {
      throw deleteThrows!;
    }
  }

  @override
  Future<FcmTestSendResult> sendTestNotification() async {
    return const FcmTestSendResult(
      ok: true,
      devices: 1,
      sent: 1,
      mock: false,
    );
  }
}

class FakeSettings implements SettingsRepositoryPort {
  FakeSettings({this.appId, this.pushNotificationsEnabled = false});

  bool mapsAndLocationEnabled = false;

  @override
  Future<bool> getMapsAndLocationEnabled() async => mapsAndLocationEnabled;

  @override
  Future<void> setMapsAndLocationEnabled(bool value) async {
    mapsAndLocationEnabled = value;
  }

  // Device choice, independent of OS permission and banner dismissal.
  bool pushNotificationsEnabled;

  @override
  Future<bool> getPushNotificationsEnabled() async => pushNotificationsEnabled;

  @override
  Future<void> setPushNotificationsEnabled(bool value) async {
    pushNotificationsEnabled = value;
  }

  String? appId;
  int setAppIdCalls = 0;
  LastFcmRegistration? _last;

  @override
  Future<String?> getAppId() async => appId;

  @override
  Future<void> setAppId(String value) async {
    setAppIdCalls++;
    appId = value;
  }

  @override
  Future<LastFcmRegistration?> getLastFcmRegistration() async => _last;

  @override
  Future<void> setLastFcmRegistration(LastFcmRegistration? value) async {
    _last = value;
  }

  @override
  Future<bool?> getIsIntroEnabled() async => null;

  @override
  Future<void> setIsIntroEnabled(bool value) async {}

  bool? _fieldActivityEnabled;

  @override
  Future<bool?> getFieldActivityEnabled() async => _fieldActivityEnabled;

  @override
  Future<void> setFieldActivityEnabled(bool value) async {
    _fieldActivityEnabled = value;
  }

  @override
  Future<String?> getThemeModeName() async => null;

  @override
  Future<void> setThemeMode(String value) async {}

  @override
  Future<String?> getChatTintName() async => null;

  @override
  Future<void> setChatTint(String value) async {}

  @override
  Future<String?> getChatPatternName() async => null;

  @override
  Future<void> setChatPattern(String value) async {}

  @override
  Future<String?> getLocalePreference() async => null;

  @override
  Future<void> setLocalePreference(String value) async {}

  bool notificationPromptDismissed = false;

  @override
  Future<bool> getNotificationPromptDismissed() async =>
      notificationPromptDismissed;

  @override
  Future<void> setNotificationPromptDismissed(bool value) async {
    notificationPromptDismissed = value;
  }

  bool _assistantConnectionHintDismissed = false;

  final _offerHistory = <String, NotificationOfferHistory>{};

  @override
  Future<NotificationOfferHistory> getNotificationOfferHistory(
    String accountId,
  ) async => _offerHistory[accountId] ?? const NotificationOfferHistory();

  @override
  Future<void> setNotificationOfferHistory(
    String accountId,
    NotificationOfferHistory value,
  ) async => _offerHistory[accountId] = value;

  @override
  Future<bool> getAssistantConnectionHintDismissed() async =>
      _assistantConnectionHintDismissed;

  @override
  Future<void> setAssistantConnectionHintDismissed(bool value) async {
    _assistantConnectionHintDismissed = value;
  }

  @override
  Future<bool> getForwardAvatarHintDismissed() async => true;

  @override
  Future<void> setForwardAvatarHintDismissed(bool value) async {}
}
