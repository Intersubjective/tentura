import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura/app/platform/platform_info.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';

import '../../domain/entity/notification_browser.dart';
import '../../domain/entity/notification_permissions.dart';
import '../../domain/exception.dart';
import '../../domain/use_case/fcm_case.dart';
import '../../domain/use_case/notification_offer_case.dart';
import '../../fcm_debug_log.dart';
import 'fcm_state.dart';

/// Global Cubit
@singleton
class FcmCubit extends Cubit<FcmState> with WidgetsBindingObserver {
  FcmCubit(
    this._fcmCase,
    this._authCase,
  ) : super(const FcmState()) {
    fcmLog('FcmCubit: constructed platform=$platformName');
    if (kIsWeb) {
      WidgetsBinding.instance.addObserver(this);
    }
    _tokenRefreshSubscription = _fcmCase.onTokenRefresh.listen(
      (token) {
        fcmLog(
          'FcmCubit: onTokenRefresh fingerprint=${fcmTokenFingerprint(token)}',
        );
        if (_activeAccountId.isEmpty) {
          return;
        }
        unawaited(() async {
          try {
            await _syncToken(
              accountId: _activeAccountId,
              token: token,
              forceRegister: true,
            );
          } catch (e, st) {
            fcmLog('FcmCubit: token refresh register failed: $e');
            fcmLog('FcmCubit: stack: $st');
          }
        }());
      },
      cancelOnError: false,
    );
    _currentAccountChangesSubscription = _authCase
        .currentAccountChanges()
        .listen(
          _onAccountChanges,
          cancelOnError: false,
        );
  }

  final FcmCase _fcmCase;

  final AuthCase _authCase;

  /// Fixed for the life of the page, so not part of the state.
  NotificationBrowser get browser => _fcmCase.browser;

  late final StreamSubscription<String> _tokenRefreshSubscription;

  late final StreamSubscription<String> _currentAccountChangesSubscription;

  String _activeAccountId = '';

  Timer? _visibilityResyncTimer;

  Timer? _coldStartRetryTimer;

  /// Native can request permission during account load only for a device
  /// that already opted in. Web still needs a gesture to show its prompt.
  @visibleForTesting
  static bool? debugAsksOnLoad;

  static bool get _asksOnLoad => debugAsksOnLoad ?? !kIsWeb;

  //
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!kIsWeb || state != AppLifecycleState.resumed) {
      return;
    }
    if (_activeAccountId.isEmpty) {
      return;
    }
    _visibilityResyncTimer?.cancel();
    _visibilityResyncTimer = Timer(const Duration(seconds: 2), () {
      unawaited(() async {
        try {
          // The person may have changed the permission in the browser's site
          // settings while away. Firebase's getToken() asks for permission
          // itself when nobody has answered yet, so never call it then.
          if (!await _fcmCase.isPushEnabled() ||
              !await _refreshPermissionStatus()) {
            return;
          }
          await _syncToken(accountId: _activeAccountId);
        } catch (e, st) {
          fcmLog('FcmCubit: visibility resync failed: $e');
          fcmLog('FcmCubit: stack: $st');
        }
      }());
    });
  }

  /// Manual retry for Settings → Debug: bypasses the "already synced" cache
  /// and forces a fresh `fcmTokenRegister` call for the active account, so a
  /// stuck device (stale record, past rejection, ...) doesn't have to wait
  /// out the TTL. Unlike the background paths above, this does not swallow
  /// errors — the caller shows success/failure to the user.
  Future<void> forceReregister() async {
    if (_activeAccountId.isEmpty) {
      throw const FcmNoActiveAccountException();
    }
    final permissions = await _fcmCase.requestPermission();
    emit(state.copyWith(permissions: permissions));
    if (!permissions.authorized) {
      throw const FcmPermissionDeniedException();
    }
    await _syncToken(accountId: _activeAccountId, forceRegister: true);
  }

  /// Asks for notification permission. Call it straight from a tap handler:
  /// browsers only show their prompt inside a user gesture.
  Future<void> setPushEnabled(bool enabled) async {
    if (enabled) {
      await requestPermissionFromUser();
      return;
    }
    _visibilityResyncTimer?.cancel();
    _coldStartRetryTimer?.cancel();
    await _fcmCase.setPushEnabled(false);
    if (isClosed) return;
    emit(
      state.copyWith(
        pushEnabled: false,
        appId: '',
        token: null,
        permissions: const NotificationPermissions(),
      ),
    );
  }

  Future<void> requestPermissionFromUser() async {
    // Called through unawaited(...) from tap handlers: a plugin error must not
    // escape as an uncaught zone error. Re-read the status so the prompt
    // reflects what the browser now says.
    final NotificationPermissions permissions;
    final NotificationPermissionStatus status;
    try {
      // Both start before the first await: the prompt must stay inside the
      // tap, and the consent write goes first because Firebase reads it.
      final enabling = _fcmCase.setPushEnabled(true);
      final request = _fcmCase.requestPermissionInGesture()..ignore();
      await enabling;
      if (isClosed) return;
      emit(state.copyWith(pushEnabled: true));
      permissions = await request;
      status = permissions.authorized
          ? NotificationPermissionStatus.granted
          : await _fcmCase.permissionStatus();
    } catch (e, st) {
      fcmLog('FcmCubit: user-requested permission failed: $e');
      fcmLog('FcmCubit: stack: $st');
      try {
        await _refreshPermissionStatus();
      } catch (e) {
        fcmLog('FcmCubit: permission status read failed: $e');
      }
      return;
    }
    if (isClosed) return;
    emit(
      state.copyWith(
        permissions: permissions,
        permissionStatus: status,
      ),
    );
    fcmLog('FcmCubit: user-requested permission status=${status.name}');
    if (!permissions.authorized || _activeAccountId.isEmpty) {
      return;
    }
    final accountId = _activeAccountId;
    try {
      final synced = await _syncToken(accountId: accountId);
      if (!synced) {
        _scheduleColdStartRetry(accountId);
      }
    } catch (e, st) {
      fcmLog('FcmCubit: sync after user grant failed: $e');
      fcmLog('FcmCubit: stack: $st');
    }
  }

  /// "Not now" on the in-app prompt; remembered on this device, and pauses
  /// the account's offers.
  Future<void> dismissPermissionPrompt() async {
    final accountId = _activeAccountId;
    emit(state.copyWith(permissionPromptDismissed: true));
    await _fcmCase.dismissPermissionPrompt();
    if (accountId.isNotEmpty && GetIt.I.isRegistered<NotificationOfferCase>()) {
      await GetIt.I<NotificationOfferCase>().snooze(accountId: accountId);
    }
  }

  @override
  @disposeMethod
  Future<void> close() async {
    fcmLog('FcmCubit: closing');
    _visibilityResyncTimer?.cancel();
    _coldStartRetryTimer?.cancel();
    if (kIsWeb) {
      WidgetsBinding.instance.removeObserver(this);
    }
    await _currentAccountChangesSubscription.cancel();
    await _tokenRefreshSubscription.cancel();
    return super.close();
  }

  Future<void> _onAccountChanges(String accountId) async {
    _activeAccountId = accountId;

    if (accountId.isEmpty) {
      fcmLog('FcmCubit: account cleared, unregistering device');
      try {
        await _fcmCase.unregisterCurrentDevice();
      } catch (e, st) {
        fcmLog('FcmCubit: unregister on clear failed: $e');
        fcmLog('FcmCubit: stack: $st');
      }
      return;
    }

    fcmLog('FcmCubit: account changed accountId=$accountId');

    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final enabled = await _fcmCase.isPushEnabled();
      if (isClosed || _activeAccountId != accountId) return;
      emit(state.copyWith(pushEnabled: enabled));
      final canSync =
          enabled && _asksOnLoad || await _refreshPermissionStatus() && enabled;
      if (!canSync || isClosed || _activeAccountId != accountId) {
        // Not granted (yet): leave the asking to the in-app prompt.
        if (!isClosed) {
          emit(state.copyWith(status: const StateIsSuccess()));
        }
        return;
      }
      final permissions = await _fcmCase.requestPermission();
      emit(
        state.copyWith(
          permissions: permissions,
        ),
      );
      fcmLog(
        'FcmCubit: permission authorized=${permissions.authorized}',
      );
      if (!permissions.authorized) {
        return;
      }
      final synced = await _syncToken(accountId: accountId);
      if (!synced) {
        _scheduleColdStartRetry(accountId);
      }
    } catch (e, st) {
      fcmLog('FcmCubit: account FCM setup failed: $e');
      fcmLog('FcmCubit: stack: $st');
      if (!isClosed) {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
    }
  }

  /// Re-reads the permission (and the prompt's dismissal) without prompting.
  /// Returns whether notifications are granted.
  Future<bool> _refreshPermissionStatus() async {
    final status = await _fcmCase.permissionStatus();
    final dismissed = await _fcmCase.isPermissionPromptDismissed();
    if (isClosed) return false;
    final granted = status == NotificationPermissionStatus.granted;
    emit(
      state.copyWith(
        permissionStatus: status,
        permissionPromptDismissed: dismissed,
        permissions: granted
            ? state.permissions
            : const NotificationPermissions(),
      ),
    );
    fcmLog('FcmCubit: permission status=${status.name} dismissed=$dismissed');
    return granted;
  }

  /// A newly enabled device can briefly have no token while the SDK and
  /// its service worker come up. Retry once without prompting again.
  void _scheduleColdStartRetry(String accountId) {
    _coldStartRetryTimer?.cancel();
    _coldStartRetryTimer = Timer(const Duration(seconds: 3), () {
      unawaited(() async {
        try {
          fcmLog('FcmCubit: cold-start retry accountId=$accountId');
          await _syncToken(accountId: accountId);
        } catch (e, st) {
          fcmLog('FcmCubit: cold-start retry failed: $e');
          fcmLog('FcmCubit: stack: $st');
        }
      }());
    });
  }

  //
  //
  /// Returns false when there is no platform token yet.
  Future<bool> _syncToken({
    required String accountId,
    String? token,
    bool forceRegister = false,
  }) async {
    if (!await _fcmCase.isPushEnabled() ||
        isClosed ||
        _activeAccountId != accountId) {
      return true;
    }
    fcmLog(
      'FcmCubit: sync start platform=$platformName '
      'incoming=${fcmTokenFingerprint(token)} force=$forceRegister',
    );
    try {
      final appId = await _fcmCase.syncTokenForAccount(
        accountId: accountId,
        platform: platformName,
        token: token,
        forceRegister: forceRegister,
      );
      if (appId == null) {
        return false;
      }
      if (isClosed ||
          _activeAccountId != accountId ||
          !await _fcmCase.isPushEnabled()) {
        return true;
      }
      final resolved = token ?? state.token;
      fcmLog(
        'FcmCubit: sync done appId=$appId '
        'token=${fcmTokenFingerprint(resolved)}',
      );
      emit(
        state.copyWith(
          appId: appId,
          token: resolved,
          status: StateStatus.isSuccess,
        ),
      );
      return true;
    } catch (e, st) {
      fcmLog('FcmCubit: sync failed: $e');
      fcmLog('FcmCubit: stack: $st');
      rethrow;
    }
  }
}
