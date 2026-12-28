@Tags(['repo-files'])
library;

import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Mock;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/notification/data/repository/fcm_remote_repository.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/entity/notification_permissions.dart';
import 'package:tentura/features/notification/domain/use_case/fcm_case.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification_settings/data/repository/notification_settings_repository.dart';
import 'package:tentura/features/notification_settings/domain/entity/notification_settings.dart';
import 'package:tentura/features/notification_settings/ui/bloc/notification_settings_cubit.dart';
import 'package:tentura/features/notification_settings/ui/screen/notification_settings_screen.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/privacy/push_choice_storage_native.dart'
    if (dart.library.js_interop) '../../support/privacy/push_choice_storage_web.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../notification/fcm_case_test.dart';
import '../notification/notification_explain_content.dart';

const _account = 'Uviewer000001';
const _appId = 'installed-app-id';
final _l10n = lookupL10n(const Locale('ru'));
final _choice = find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.identifier == 'privacy-push-notifications',
  description: 'device push choice',
);

void main() {
  testWidgets(
    'push is off on a new install and the settings switch enrolls this device once',
    (
      tester,
    ) async {
      await _exercise(tester, (h) async {
        expect(_choice, findsOneWidget, reason: 'Provide a device push switch');
        expect(h.switchValue, isFalse);
        expect(h.local.requestPermissionCalls, 0);
        expect(h.fcmOperations, isEmpty);

        await h.toggle();
        expect(explainSheet, findsOneWidget, reason: 'Explain before asking');
        expect(h.switchValue, isFalse);
        expect(h.local.requestPermissionCalls, 0);
        expect(h.fcmOperations, isEmpty);

        await tester.tap(sheetAction(_l10n.notificationPromptAllow));
        // No frame yet: a deferred request loses the browser gesture.
        expect(h.local.requestPermissionCalls, 1);
        await tester.pumpAndSettle();
        expect(explainSheet, findsNothing);
        expect(h.switchValue, isTrue);
        expect(h.local.requestPermissionCalls, 1);
        expect(h.fcmOperations.map((r) => r.operationName), [
          'FcmRegisterToken',
        ]);
        expect(h.fcmOperations.single.variables, containsPair('appId', _appId));
        expect(
          h.fcmOperations.single.variables,
          containsPair('token', 'device-token'),
        );
        expect(
          (await h.newRepository().getLastFcmRegistration())?.accountId,
          _account,
        );

        await h.reopen();
        expect(
          h.switchValue,
          isTrue,
          reason: 'A new repository reads the saved on choice',
        );
      });
    },
  );

  testWidgets(
    '"Not now" on the explain sheet keeps push off and is remembered',
    (tester) async {
      await _exercise(tester, (h) async {
        await h.toggle();
        expect(explainSheet, findsOneWidget);

        await tester.tap(sheetAction(_l10n.notificationPromptDismiss));
        await tester.pumpAndSettle();

        expect(explainSheet, findsNothing);
        expect(h.switchValue, isFalse);
        expect(h.local.requestPermissionCalls, 0);
        expect(h.fcmOperations, isEmpty);
        final stored = h.newRepository();
        expect(await stored.getNotificationPromptDismissed(), isTrue);
        expect(await stored.getPushNotificationsEnabled(), isFalse);
        expect(
          find.widgetWithText(
            ListTile,
            _l10n.notificationPermissionDeviceTitle,
          ),
          findsOneWidget,
        );
        expect(find.text(_l10n.notificationPromptAllow), findsOneWidget);
      });
    },
  );

  testWidgets(
    'refusing the system dialog after the switch closes the sheet and '
    'registers nothing',
    (tester) async {
      await _exercise(tester, (h) async {
        h.local
          ..permissionAfterRequest = NotificationPermissionStatus.denied
          ..permissionResult = const NotificationPermissions();
        await h.toggle();
        expect(explainSheet, findsOneWidget);
        expect(h.local.requestPermissionCalls, 0);

        await tester.tap(sheetAction(_l10n.notificationPromptAllow));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        expect(h.local.requestPermissionCalls, 1);
        expect(explainSheet, findsNothing);
        expect(h.fcmOperations, isEmpty);
      });
    },
  );

  for (final (way, close) in <(String, Future<void> Function(WidgetTester))>[
    ('a tap outside', (tester) => tester.tapAt(const Offset(5, 5))),
    ('the system Back', (tester) => tester.binding.handlePopRoute()),
  ]) {
    testWidgets(
      'closing the sheet opened by the switch by $way leaves push off and is '
      'not an answer',
      (tester) async {
        await _exercise(tester, (h) async {
          await h.toggle();
          expect(explainSheet, findsOneWidget);

          await close(tester);
          await tester.pumpAndSettle();

          expect(explainSheet, findsNothing);
          expect(h.switchValue, isFalse);
          expect(h.local.requestPermissionCalls, 0);
          expect(h.fcmOperations, isEmpty);
          final stored = h.newRepository();
          expect(await stored.getNotificationPromptDismissed(), isFalse);
          expect(await stored.getPushNotificationsEnabled(), isFalse);
        });
      },
    );
  }

  testWidgets(
    'a system dialog closed without an answer after the switch leaves the '
    'sheet closed and registers nothing',
    (tester) async {
      await _exercise(tester, (h) async {
        h.local
          ..permissionAfterRequest = NotificationPermissionStatus.notDetermined
          ..permissionResult = const NotificationPermissions();
        await h.toggle();
        expect(explainSheet, findsOneWidget);

        await tester.tap(sheetAction(_l10n.notificationPromptAllow));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        expect(h.local.requestPermissionCalls, 1);
        expect(explainSheet, findsNothing);
        expect(h.fcmOperations, isEmpty);
      });
    },
  );

  testWidgets(
    'where push is unsupported the switch opens no explain sheet',
    (tester) async {
      await _exercise(tester, (h) async {
        await h.toggle();

        expect(explainSheet, findsNothing);
      }, permission: NotificationPermissionStatus.unsupported);
    },
  );

  testWidgets(
    'with permission already granted the switch registers without a sheet',
    (tester) async {
      await _exercise(tester, (h) async {
        expect(h.switchValue, isFalse);

        await h.toggle();

        expect(explainSheet, findsNothing);
        expect(h.switchValue, isTrue);
        expect(h.fcmOperations.map((r) => r.operationName), [
          'FcmRegisterToken',
        ]);
      }, permission: NotificationPermissionStatus.granted);
    },
  );

  testWidgets(
    'withdrawing push deletes the stored device registration and keeps it off',
    (
      tester,
    ) async {
      await _exercise(tester, (h) async {
        expect(
          (await h.newRepository().getLastFcmRegistration())?.appId,
          _appId,
        );
        expect(h.fcmOperations.map((r) => r.operationName), [
          'FcmRegisterToken',
        ]);
        expect(
          _choice,
          findsOneWidget,
          reason: 'An enrolled device needs a withdrawal control',
        );
        expect(h.switchValue, isTrue);
        final requestsBefore = h.local.requestPermissionCalls;

        await h.toggle();
        expect(h.switchValue, isFalse);
        expect(h.fcmOperations.map((r) => r.operationName), [
          'FcmRegisterToken',
          'FcmTokenDelete',
        ]);
        expect(h.fcmOperations.last.variables, {'appId': _appId});
        expect(await h.newRepository().getLastFcmRegistration(), isNull);

        h.refresh.add('refreshed-token');
        await tester.pump();
        h.changeAccount('Uviewer000002');
        h.local.token = 'new-account-token';
        await tester.pump();
        h.push.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(h.local.requestPermissionCalls, requestsBefore);
        expect(h.fcmOperations.map((r) => r.operationName), [
          'FcmRegisterToken',
          'FcmTokenDelete',
        ]);
        await h.reopen();
        expect(h.switchValue, isFalse, reason: 'Off is saved on the device');
      }, startEnrolled: true);
    },
  );
}

// The browser uses fetch for the cookie session. Keep the VM's real wire
// test and double only the remote ports for the browser lifecycle run.
class _BrowserPreferences extends NotificationSettingsRepository {
  const _BrowserPreferences(super._remoteApiService);

  @override
  Future<NotificationSettings> fetch() async => NotificationSettings.empty();
}

class _BrowserFcmRemote extends FakeFcmRemote {
  _BrowserFcmRemote(this.operations);
  final List<WireSent> operations;

  @override
  Future<void> registerToken({
    required String appId,
    required String token,
    required String platform,
  }) async {
    operations.add((
      operationName: 'FcmRegisterToken',
      variables: {'appId': appId, 'token': token, 'platform': platform},
    ));
  }

  @override
  Future<void> deleteToken({required String appId}) async {
    operations.add((
      operationName: 'FcmTokenDelete',
      variables: {'appId': appId},
    ));
  }
}

class _Account extends EmptyAuthLocal {
  _Account(this.changes);
  final Stream<String> changes;

  @override
  Stream<String> currentAccountChanges() => changes;
}

class _Router extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

typedef _Harness = ({
  SettingsRepositoryPort Function() newRepository,
  bool Function() readSwitch,
  Future<void> Function() toggle,
  Future<void> Function() reopen,
  List<WireSent> Function() readOperations,
  FakeFcmLocal local,
  FcmCubit push,
  StreamController<String> refresh,
  void Function(String) changeAccount,
});

extension on _Harness {
  bool get switchValue => readSwitch();
  List<WireSent> get fcmOperations => readOperations();
}

Future<void> _exercise(
  WidgetTester tester,
  Future<void> Function(_Harness) verify, {
  bool startEnrolled = false,
  NotificationPermissionStatus permission =
      NotificationPermissionStatus.notDetermined,
}) async {
  await usePhoneSurface(tester);
  final log = Logger('push-choice');
  final openSettings = newPushChoiceStorage();
  final settings = openSettings();
  final account = StreamController<String>.broadcast();
  var activeAccount = _account;
  final refresh = StreamController<String>.broadcast();
  addTearDown(account.close);
  addTearDown(refresh.close);
  final local = FakeFcmLocal()
    ..status = permission
    ..permissionAfterRequest = NotificationPermissionStatus.granted
    ..token = 'device-token'
    ..onTokenRefreshOverride = refresh.stream;
  final sent = <WireSent>[];
  final router = _Router();
  FcmCubit.debugAsksOnLoad = false;
  addTearDown(() => FcmCubit.debugAsksOnLoad = null);
  await withRemoteWire(
    {
      'FcmRegisterToken': {'fcmTokenRegister': true},
      'FcmTokenDelete': {'fcmTokenDelete': true},
      'NotificationPreferencesFetch': {
        'notificationPreferences': {
          '__typename': 'NotificationPreferences',
          'accountId': _account,
          'pushCategories': <String>[],
          'emailCategories': <String>[],
          'mutedInAppEventClasses': <String>[],
          'quietHoursStart': null,
          'quietHoursEnd': null,
          'tzOffsetMinutes': 0,
          'emailDigest': 'daily',
          'statementReviewDigest': false,
          'snoozeUntil': null,
          'lockScreenSafe': false,
          'locale': 'ru',
        },
      },
    },
    sent,
    (remote) async {
      final prefs = NotificationSettingsCubit(
        repository: kIsWeb
            ? _BrowserPreferences(remote)
            : NotificationSettingsRepository(remote),
        effects: FakeUiEffectPort(),
      );
      FcmCubit newPush(
        SettingsRepositoryPort settings,
        Stream<String> accounts,
      ) => FcmCubit(
        FcmCase(
          local,
          kIsWeb
              ? _BrowserFcmRemote(sent)
              : FcmRemoteRepository(remoteApiService: remote, log: log),
          settings,
        ),
        buildTestAuthCase(_Account(accounts), EmptyAuthRemote()),
      );
      final push = newPush(settings, account.stream);
      GetIt.I
        ..registerSingleton<SettingsRepositoryPort>(settings)
        ..registerSingleton<FcmCubit>(push);
      addTearDown(GetIt.I.reset);
      addTearDown(prefs.close);
      addTearDown(push.close);
      await tester.runAsync(() async {
        await settings.setAppId(_appId);
        await prefs.fetch();
      });
      expect(prefs.state.isLoading, isFalse);
      account.add(_account);
      await tester.pump();
      if (startEnrolled) {
        await tester.runAsync(push.requestPermissionFromUser);
      }

      Future<void> render() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: RouterScope(
                controller: router,
                stateHash: 0,
                inheritableObserversBuilder: () => const [],
                child: StackRouterScope(
                  controller: router,
                  stateHash: 0,
                  child: BlocProvider.value(
                    value: prefs,
                    child: const NotificationSettingsScreen(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await render();
      await verify((
        newRepository: openSettings,
        readSwitch: () {
          final switchFinder = find.descendant(
            of: _choice,
            matching: find.byType(Switch),
            matchRoot: true,
          );
          return tester.widget<Switch>(switchFinder).value;
        },
        toggle: () async {
          final switchFinder = find.descendant(
            of: _choice,
            matching: find.byType(Switch),
            matchRoot: true,
          );
          await tester.ensureVisible(switchFinder);
          await tester.tap(switchFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
        reopen: () async {
          await tester.pumpWidget(const SizedBox.shrink());
          await GetIt.I.unregister<SettingsRepositoryPort>();
          await GetIt.I.unregister<FcmCubit>();
          // A fresh device session gets its own account event. Shut down the
          // old fixture in teardown, outside the widget test's fake clock.
          final reopenedSettings = openSettings();
          final reopenedPush = newPush(
            reopenedSettings,
            Stream.value(activeAccount),
          );
          addTearDown(reopenedPush.close);
          GetIt.I
            ..registerSingleton<SettingsRepositoryPort>(reopenedSettings)
            ..registerSingleton<FcmCubit>(reopenedPush);
          await render();
        },
        readOperations: () =>
            sent.where((r) => r.operationName.startsWith('Fcm')).toList(),
        local: local,
        push: push,
        refresh: refresh,
        changeAccount: (id) {
          activeAccount = id;
          account.add(id);
        },
      ));
    },
  );
}
