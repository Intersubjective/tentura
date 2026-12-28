import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/env.dart';
import 'package:tentura/data/service/firebase_service.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/notification/data/repository/fcm_local_repository.dart';
import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/main.dart' as app;

import 'e2e_test_helpers.dart';

Future<RequestsSetupBrowserPermission> launchRequestsSetupApp(
  WidgetTester tester,
) async {
  expect(kIsWeb, isTrue);
  final browser = RequestsSetupBrowserPermission();
  addTearDown(browser.restore);
  await launchApp(() async {
    // Synthetic configuration enables the shipped Firebase/FlutterFire
    // stack without credentials. A "default" browser answer prevents token
    // registration. Only the native requestPermission function is stubbed.
    final getIt = GetIt.I
      ..registerSingleton<Env>(
        const Env(
          firebaseApiKey: 'AIza-test-only',
          firebaseAppId: '1:123456789:web:0123456789abcdef',
          firebaseProjectId: 'tentura-local-e2e',
          firebaseMessagingSenderId: '123456789',
        ),
      )
      ..skipDoubleRegistration = true;
    try {
      await app.main();
    } finally {
      getIt.skipDoubleRegistration = false;
    }
  });
  await pumpSettleBounded(tester);
  // Firebase starts only once push is enabled on this device.
  expect(GetIt.I<FirebaseService>().isInitialized, isFalse);
  expect(GetIt.I<FirebaseService>().canInitialize, isTrue);
  expect(GetIt.I<FcmLocalRepositoryPort>(), isA<FcmLocalRepository>());
  expect(web.Notification.permission, 'default');
  return browser;
}

Future<void> openRequestsForSetup(WidgetTester tester) async {
  final getIt = GetIt.I;
  final id = getIt<AuthCubit>().state.currentAccountId;
  final orientation = getIt<HomeOrientationPreferencesPort>();
  await orientation.setActivated(userId: id);
  await orientation.setOrientationDismissed(userId: id);
  await goToPath(tester, kPathMyWork);
  final desk = find.byType(MyWorkScreen);
  final email = getIt<EmailDiscoverabilityCubit>();
  await pumpUntil(
    tester,
    () {
      if (desk.evaluate().isEmpty) return false;
      final state = tester.element(desk).read<MyWorkCubit>().state;
      return state.firstLoadDone &&
          email.state != null &&
          getIt<FcmCubit>().state.showsPermissionPrompt;
    },
    label:
        'Requests, the email setting and undecided browser permission have loaded',
  );
  await pumpSettleBounded(tester);
}

@JS('Notification')
external JSObject get _notification;

/// Count actual JS calls without opening a native, non-automatable prompt.
class RequestsSetupBrowserPermission {
  RequestsSetupBrowserPermission() {
    _original = _notification['requestPermission'];
    _notification['requestPermission'] = (() {
      requests++;
      return Future.value('default'.toJS).toJS;
    }).toJS;
  }

  late final JSAny? _original;
  int requests = 0;

  void restore() => _notification['requestPermission'] = _original;
}
