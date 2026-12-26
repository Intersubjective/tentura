import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/use_case/fcm_case.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/settings/domain/port/email_discoverability_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../notification/fcm_case_test.dart';
import 'requests_title_test_support.dart';

Finder get setupChip => find.byType(TenturaSetupChip);
Finder get setupPanel => find.byWidgetPredicate(
  (widget) => widget is BottomSheet || widget is Dialog,
  description: 'the setup sheet or dialog',
);

void expectSetupCount(int count) {
  expect(setupChip, count == 0 ? findsNothing : findsOneWidget);
  if (count > 0) {
    expect(setupChip.hitTestable(), findsOneWidget);
    expect(
      descendantOf(
        descendantOf(setupChip, find.byType(TenturaCountBadge)),
        find.text('$count'),
      ),
      findsOneWidget,
    );
  }
}

Future<Finder> openSetup(WidgetTester tester) async {
  expect(setupChip.hitTestable(), findsOneWidget);
  await tester.tap(setupChip);
  await tester.pumpAndSettle();
  expect(setupPanel, findsOneWidget);
  return setupPanel;
}

Future<SetupFcmCubit> mountRequestsWithSetup(
  WidgetTester tester, {
  RequestsDeskStub? desk,
  NotificationPermissionStatus permission =
      NotificationPermissionStatus.notDetermined,
  bool notificationDismissed = false,
  bool emailDismissed = false,
  Size size = requestsPhone,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
  String? browserUserAgent,
  bool installedWebApp = false,
}) async {
  final previous = FcmCubit.debugAsksOnLoad;
  FcmCubit.debugAsksOnLoad = false;
  addTearDown(() => FcmCubit.debugAsksOnLoad = previous);
  final local = FakeFcmLocal()
    ..status = permission
    ..browserUserAgent = browserUserAgent
    ..isInstalledWebApp = installedWebApp
    ..token = 'setup-device-token';
  final preferences = FakeSettings(appId: 'setup-app')
    ..notificationPromptDismissed = notificationDismissed;
  final fcm = SetupFcmCubit(local, preferences);
  final email = EmailDiscoverabilityCubit(
    _EmailSetting(dismissed: emailDismissed),
    GetIt.I<AuthCubit>(),
    FakeUiEffectPort(),
  );
  GetIt.I
    ..registerSingleton<FcmCubit>(fcm, dispose: (cubit) => cubit.close())
    ..registerSingleton<EmailDiscoverabilityCubit>(
      email,
      dispose: (cubit) => cubit.close(),
    );
  await mountRequests(
    tester,
    desk ?? stubRequestsDesk(loadedRequests(inProgress: 1)),
    size: size,
    brightness: brightness,
    locale: locale,
    textScale: textScale,
  );
  await tester.pumpAndSettle();
  expect(email.state?.explainerDismissed, emailDismissed);
  expect(fcm.state.permissionStatus, permission);
  expect(fcm.state.permissionPromptDismissed, notificationDismissed);
  return fcm;
}

RegExp finishSetupLabel(Locale locale) => locale.languageCode == 'ru'
    ? RegExp(
        r'заверш[а-яё]*\s+настройк|законч[а-яё]*\s+настройк',
        caseSensitive: false,
        unicode: true,
      )
    : RegExp('Finish setup', caseSensitive: false);

Finder setupTitle(Locale locale) =>
    descendantOf(setupPanel, find.textContaining(finishSetupLabel(locale)));

Finder setupAction(String label) => descendantOf(setupPanel, find.text(label));

L10n setupL10n(Locale locale) => lookupL10n(locale);

/// Counts entry to the tap-only methods, without replacing their behavior.
class SetupFcmCubit extends FcmCubit {
  SetupFcmCubit(this.local, this.preferences)
    : super(
        FcmCase(local, FakeFcmRemote(), preferences),
        buildTestAuthCase(_SignedInAccount(), EmptyAuthRemote()),
      );

  final FakeFcmLocal local;
  final FakeSettings preferences;
  int permissionTaps = 0;
  int dismissals = 0;

  @override
  Future<void> requestPermissionFromUser() {
    permissionTaps++;
    return super.requestPermissionFromUser();
  }

  @override
  Future<void> dismissPermissionPrompt() {
    dismissals++;
    return super.dismissPermissionPrompt();
  }
}

class _SignedInAccount extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value(requestsTestViewerId);

  @override
  Future<String> getCurrentAccountId() async => requestsTestViewerId;
}

class _EmailSetting implements EmailDiscoverabilityRepositoryPort {
  _EmailSetting({required this.dismissed});

  bool dismissed;
  bool _enabled = false;

  @override
  Future<bool> fetchEnabled() async => _enabled;

  @override
  Future<bool> isExplainerDismissed() async => dismissed;

  @override
  Future<bool> setEnabled({required bool enabled}) async => _enabled = enabled;

  @override
  Future<void> dismissExplainer() async => dismissed = true;
}
