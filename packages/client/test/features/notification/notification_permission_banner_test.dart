import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/entity/notification_permissions.dart';
import 'package:tentura/features/notification/domain/use_case/fcm_case.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';

import '../auth/auth_test_helpers.dart';
import '../my_work/requests_setup_test_support.dart';
import '../my_work/requests_title_test_support.dart';
import 'fcm_case_test.dart';
import 'notification_explain_content.dart';

class _Harness {
  _Harness(NotificationPermissionStatus status)
    : local = FakeFcmLocal()
        ..status = status
        ..token = 'tok',
      remote = FakeFcmRemote(),
      settings = FakeSettings(appId: 'app-1') {
    cubit = FcmCubit(
      FcmCase(local, remote, settings),
      buildTestAuthCase(_SignedInAuthLocal(), EmptyAuthRemote()),
    );
  }

  final FakeFcmLocal local;
  final FakeFcmRemote remote;
  final FakeSettings settings;
  late final FcmCubit cubit;
}

Future<_Harness> _pump(
  WidgetTester tester,
  NotificationPermissionStatus status, {
  Widget? child,
  Locale locale = const Locale('en'),
  bool settingsTile = false,
  bool? inBrowserTab,
  bool dismissed = false,
  bool bannerAndRow = false,
}) async {
  FcmCubit.debugAsksOnLoad = false;
  addTearDown(() => FcmCubit.debugAsksOnLoad = null);
  final h = _Harness(status);
  h.settings.notificationPromptDismissed = dismissed;
  addTearDown(h.cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: bannerAndRow
              ? SingleChildScrollView(
                  child: Column(
                    children: [
                      NotificationPermissionBanner(cubit: h.cubit),
                      NotificationPermissionDeviceTile(cubit: h.cubit),
                    ],
                  ),
                )
              : settingsTile
              ? NotificationPermissionDeviceTile(
                  cubit: h.cubit,
                  inBrowserTab: inBrowserTab,
                )
              : Column(
                  children: [
                    NotificationPermissionBanner(cubit: h.cubit),
                    Expanded(child: Center(child: child ?? const Text('home'))),
                  ],
                ),
        ),
      ),
    ),
  );
  await tester.pump();
  return h;
}

final _allow = find.text('Turn on');
final _notNow = find.text('Not now');
final _title = find.text('Turn on notifications?');

void main() {
  group('Setup notification permission', () {
    setUpRequestsTitleTests();
    final l10n = lookupL10n(const Locale('en'));

    testWidgets(
      'one Turn on tap immediately requests platform permission once',
      (tester) async {
        final fcm = await mountRequestsWithSetup(tester);
        await openSetup(tester);
        expect(fcm.permissionTaps, 0);
        expect(fcm.local.requestPermissionCalls, 0);
        final turnOn = setupAction(l10n.notificationPromptAllow).hitTestable();
        expect(turnOn, findsOneWidget);
        await tester.tap(turnOn);
        // Do not advance a frame: deferring entry loses the browser gesture.
        expect(fcm.permissionTaps, 1);
        expect(fcm.local.requestPermissionCalls, 1);
        await tester.pumpAndSettle();
        expect(fcm.permissionTaps, 1);
        expect(fcm.local.requestPermissionCalls, 1);
      },
    );

    testWidgets(
      'one Not now tap persists dismissal without requesting permission',
      (tester) async {
        final fcm = await mountRequestsWithSetup(tester);
        await openSetup(tester);
        final notNow = setupAction(
          l10n.notificationPromptDismiss,
        ).hitTestable();
        expect(notNow, findsOneWidget);
        expect(fcm.preferences.notificationPromptDismissed, isFalse);
        await tester.tap(notNow);
        await tester.pumpAndSettle();
        expect(fcm.dismissals, 1);
        expect(fcm.preferences.notificationPromptDismissed, isTrue);
        expect(fcm.local.requestPermissionCalls, 0);
      },
    );

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      for (final permission in [
        NotificationPermissionStatus.denied,
        NotificationPermissionStatus.unsupported,
      ]) {
        testWidgets(
          '${locale.languageCode}: ${permission.name} shows its localized reason instead of Turn on and keeps the email choice',
          (tester) async {
            final fcm = await mountRequestsWithSetup(
              tester,
              permission: permission,
              locale: locale,
            );
            expectSetupCount(1);
            final panel = await openSetup(tester);
            final localized = L10n.of(tester.element(panel))!;
            final blocked = localized.setupNotificationsBlocked;
            final unsupported = localized.setupNotificationsUnsupported;
            expect(blocked, isNot(unsupported));
            final reason = permission == NotificationPermissionStatus.denied
                ? blocked
                : unsupported;
            expect(reason.trim(), isNotEmpty);
            if (locale.languageCode == 'ru') {
              expect(reason, contains(RegExp('[А-Яа-яЁё]')));
            }
            expect(descendantOf(panel, find.text(reason)), findsOneWidget);
            expect(
              setupAction(localized.notificationPromptAllow),
              findsNothing,
            );
            final email = descendantOf(
              panel,
              find.byType(EmailDiscoverabilityControl),
            );
            expect(
              descendantOf(email, find.byType(Switch)).hitTestable(),
              findsOneWidget,
            );
            expect(fcm.local.requestPermissionCalls, 0);
          },
        );
      }
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        '${locale.languageCode}: setup notification copy explains all three events and the device prompt',
        (tester) async {
          await mountRequestsWithSetup(tester, locale: locale);
          final panel = await openSetup(tester);
          final localized = lookupL10n(locale);
          // The copy may be one paragraph or several items.
          final texts = tester
              .widgetList<Text>(
                descendantOf(
                  find.byType(NotificationPermissionBanner),
                  find.byType(Text),
                ),
              )
              .map((widget) => widget.data ?? '')
              .where(
                (value) =>
                    value != localized.notificationPromptAllow &&
                    value != localized.notificationPromptDismiss,
              )
              .toList();
          expect(panel, findsOneWidget);
          final text = texts.join('\n');
          for (final example
              in locale.languageCode == 'ru'
                  ? [
                      'отправят запрос',
                      'ответят в вашем чате',
                      'примут ваше предложение',
                    ]
                  : [
                      'sends you a request',
                      'replies in your chat',
                      'accepts your offer',
                    ]) {
            expect(text, contains(example));
          }
          final device = RegExp(
            locale.languageCode == 'ru' ? 'устройств' : r'\bdevice\b',
            caseSensitive: false,
          );
          final instructions = texts.where(
            (value) =>
                value.contains(localized.notificationPromptAllow) &&
                device.hasMatch(value),
          );
          expect(instructions, isNotEmpty, reason: '$texts');
          _expectDevicePromptInstructions(
            instructions.join('\n'),
            localized,
            locale,
          );
        },
      );
    }
  });

  group('Setup notification explanation', () {
    setUpRequestsTitleTests();

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        '${locale.languageCode}: Finish setup explains with separate examples '
        'and a promise, and one "Turn on" asks without a second sheet',
        (tester) async {
          final fcm = await mountRequestsWithSetup(tester, locale: locale);
          await openSetup(tester);
          expectExplainContent(
            tester,
            find.byType(NotificationPermissionBanner),
            locale,
          );
          final turnOn = setupAction(
            lookupL10n(locale).notificationPromptAllow,
          );
          await tester.ensureVisible(turnOn);
          await tester.pumpAndSettle();
          // The setup panel may itself be a sheet; nothing may stack on it.
          final modalsBefore = explainSheet.evaluate().length;

          await tester.tap(turnOn);
          expect(fcm.local.requestPermissionCalls, 1);
          await tester.pumpAndSettle();

          expect(fcm.local.requestPermissionCalls, 1);
          expect(
            explainSheet.evaluate().length,
            lessThanOrEqualTo(modalsBefore),
          );
        },
      );
    }
  });

  group('Device-neutral notification settings', () {
    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        '${locale.languageCode}: off status directs users to Turn on and the device prompt',
        (tester) async {
          await _pump(
            tester,
            NotificationPermissionStatus.notDetermined,
            settingsTile: true,
            inBrowserTab: true,
            locale: locale,
          );
          final l10n = lookupL10n(locale);
          final row = find.widgetWithText(
            ListTile,
            l10n.notificationPermissionDeviceTitle,
          );
          final body = descendantOf(
            row,
            find.text(l10n.notificationPermissionDeviceOff),
          );
          expect(body, findsOneWidget);
          expect(
            descendantOf(
              row,
              find.text(l10n.notificationPromptAllow),
            ).hitTestable(),
            findsOneWidget,
          );
          final text = tester.widget<Text>(body).data!;
          expect(
            text,
            matches(
              locale.languageCode == 'ru'
                  ? RegExp(
                      'не включен|отключен|выключен',
                      caseSensitive: false,
                    )
                  : RegExp(
                      r'not turned on|not enabled|\boff\b',
                      caseSensitive: false,
                    ),
            ),
          );
          _expectDevicePromptInstructions(text, l10n, locale);
        },
      );
    }
  });

  testWidgets('first start: banner explains why and what to click; '
      'no browser prompt yet', (tester) async {
    final h = await _pump(tester, NotificationPermissionStatus.notDetermined);

    expect(_title, findsOneWidget);
    expect(
      find.textContaining('follow your device’s permission prompt'),
      findsOneWidget,
    );
    expect(_allow, findsOneWidget);
    expect(_notNow, findsOneWidget);
    expect(find.text('home'), findsOneWidget);
    expect(h.local.requestPermissionCalls, 0);
  });

  testWidgets('"Turn on" asks the browser, registers, and the banner goes', (
    tester,
  ) async {
    final h = await _pump(tester, NotificationPermissionStatus.notDetermined);
    h.local.permissionAfterRequest = NotificationPermissionStatus.granted;

    await tester.tap(_allow);
    await tester.pump();

    expect(h.local.requestPermissionCalls, 1);
    expect(h.remote.registerCalls, 1);
    expect(_title, findsNothing);
  });

  testWidgets(
    'turning on from the banner saves the device choice and registers once',
    (tester) async {
      final h = await _pump(tester, NotificationPermissionStatus.notDetermined);
      h.local.permissionAfterRequest = NotificationPermissionStatus.granted;
      expect(h.settings.pushNotificationsEnabled, isFalse);
      expect(h.local.requestPermissionCalls, 0);
      expect(h.remote.registerCalls, 0);

      await tester.tap(_allow);
      await tester.pumpAndSettle();

      expect(h.local.requestPermissionCalls, 1);
      expect(h.remote.registerCalls, 1);
      expect(
        (await h.settings.getLastFcmRegistration())?.accountId,
        'Utest0000001',
      );
      expect(h.settings.pushNotificationsEnabled, isTrue);
    },
  );

  testWidgets(
    'blocking in the browser dialog replaces the action with the reason',
    (
      tester,
    ) async {
      final h = await _pump(tester, NotificationPermissionStatus.notDetermined);
      h.local
        ..permissionAfterRequest = NotificationPermissionStatus.denied
        ..permissionResult = const NotificationPermissions();

      await tester.tap(_allow);
      await tester.pump();

      expect(h.remote.registerCalls, 0);
      expect(_allow, findsNothing);
      expect(
        find.text(lookupL10n(const Locale('en')).setupNotificationsBlocked),
        findsOneWidget,
      );
    },
  );

  testWidgets('closing the system dialog without an answer keeps the banner', (
    tester,
  ) async {
    final h = await _pump(tester, NotificationPermissionStatus.notDetermined);
    h.local.permissionResult = const NotificationPermissions();

    await tester.tap(_allow);
    await tester.pump();

    expect(h.local.requestPermissionCalls, 1);
    expect(_title, findsOneWidget);
  });

  testWidgets('"Not now" hides it, remembers it, never asks the browser', (
    tester,
  ) async {
    final h = await _pump(tester, NotificationPermissionStatus.notDetermined);

    await tester.tap(_notNow);
    await tester.pump();

    expect(_title, findsNothing);
    expect(h.settings.notificationPromptDismissed, isTrue);
    expect(h.local.requestPermissionCalls, 0);
  });

  testWidgets('a remembered "Not now" keeps the banner hidden next time', (
    tester,
  ) async {
    await _pump(
      tester,
      NotificationPermissionStatus.notDetermined,
      dismissed: true,
    );

    expect(_title, findsNothing);
  });

  for (final status in [
    NotificationPermissionStatus.granted,
    NotificationPermissionStatus.denied,
    NotificationPermissionStatus.unsupported,
  ]) {
    testWidgets('no Turn on action when permission is ${status.name}', (
      tester,
    ) async {
      await _pump(tester, status);
      expect(_allow, findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  }

  testWidgets('the home content keeps its state when the banner goes', (
    tester,
  ) async {
    await _pump(
      tester,
      NotificationPermissionStatus.notDetermined,
      child: const _Counter(),
    );
    await tester.tap(find.byType(_Counter));
    await tester.pump();
    expect(find.text('count 1'), findsOneWidget);

    await tester.tap(_notNow);
    await tester.pump();

    expect(_title, findsNothing);
    expect(find.text('count 1'), findsOneWidget);
  });

  testWidgets('Russian copy explains the device permission prompt', (
    tester,
  ) async {
    await _pump(
      tester,
      NotificationPermissionStatus.notDetermined,
      locale: const Locale('ru'),
    );
    expect(find.text('Включить уведомления?'), findsOneWidget);
    expect(
      find.textContaining('в запросе разрешения на вашем устройстве'),
      findsOneWidget,
    );
    expect(find.text('Не сейчас'), findsOneWidget);
  });

  // #271: the explanation says what will be sent: a request sent to you, a
  // reply in your chat, your offer accepted.
  testWidgets('banner body names all three things that will be sent', (
    tester,
  ) async {
    await _pump(tester, NotificationPermissionStatus.notDetermined);
    for (final item in [
      'sends you a request',
      'replies in your chat',
      'accepts your offer',
    ]) {
      expect(find.textContaining(item), findsOneWidget, reason: item);
    }
  });

  testWidgets('Russian banner body names all three things that will be sent', (
    tester,
  ) async {
    await _pump(
      tester,
      NotificationPermissionStatus.notDetermined,
      locale: const Locale('ru'),
    );
    for (final item in [
      'отправят запрос',
      'ответят в вашем чате',
      'примут ваше предложение',
    ]) {
      expect(find.textContaining(item), findsOneWidget, reason: item);
    }
  });

  group('Notification settings row', () {
    testWidgets('not asked yet (or banner closed): offers "Turn on"', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        NotificationPermissionStatus.notDetermined,
        settingsTile: true,
      );
      expect(find.text('Notifications on this device'), findsOneWidget);

      await _openSheetFromRow(tester, const Locale('en'));
      expect(h.local.requestPermissionCalls, 0);
      await tester.tap(sheetAction('Turn on'));
      await tester.pumpAndSettle();
      expect(h.local.requestPermissionCalls, 1);
    });

    testWidgets('blocked: points to the browser site settings', (
      tester,
    ) async {
      await _pump(
        tester,
        NotificationPermissionStatus.denied,
        settingsTile: true,
        inBrowserTab: true,
      );
      expect(find.textContaining('open the site settings'), findsOneWidget);
      expect(_allow, findsNothing);
    });

    // Review on #411: an installed PWA (e.g. from the iOS home screen) has
    // no address bar, so the browser-chrome steps can't be followed there.
    testWidgets('blocked in an installed app: points to device settings', (
      tester,
    ) async {
      await _pump(
        tester,
        NotificationPermissionStatus.denied,
        settingsTile: true,
        inBrowserTab: false,
      );
      expect(find.textContaining("your device's settings"), findsOneWidget);
      expect(find.textContaining('address bar'), findsNothing);
      expect(_allow, findsNothing);
    });

    testWidgets('blocked in an installed app: Russian copy', (tester) async {
      await _pump(
        tester,
        NotificationPermissionStatus.denied,
        settingsTile: true,
        inBrowserTab: false,
        locale: const Locale('ru'),
      );
      expect(find.textContaining('настройках устройства'), findsOneWidget);
    });

    testWidgets('outside a web build the app copy is the default', (
      tester,
    ) async {
      await _pump(
        tester,
        NotificationPermissionStatus.denied,
        settingsTile: true,
      );
      expect(find.textContaining('Blocked for this app'), findsOneWidget);
    });

    testWidgets('granted: nothing to show', (tester) async {
      await _pump(
        tester,
        NotificationPermissionStatus.granted,
        settingsTile: true,
      );
      expect(find.text('Notifications on this device'), findsNothing);
    });

    testWidgets('"Turn on" opens one explain sheet and asks nothing yet', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        NotificationPermissionStatus.notDetermined,
        settingsTile: true,
      );
      expect(explainSheet, findsNothing);

      await _openSheetFromRow(tester, const Locale('en'));

      expect(sheetAction('Turn on').hitTestable(), findsOneWidget);
      expect(sheetAction('Not now').hitTestable(), findsOneWidget);
      expect(h.local.requestPermissionCalls, 0);
      expect(h.remote.registerCalls, 0);
    });

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        '${locale.languageCode}: the explain sheet has a title, an '
        'explanation, three push examples and a promise',
        (tester) async {
          await _pump(
            tester,
            NotificationPermissionStatus.notDetermined,
            settingsTile: true,
            locale: locale,
          );
          await _openSheetFromRow(tester, locale);

          final content = expectExplainContent(tester, explainSheet, locale);

          expect(
            content.other.length,
            greaterThanOrEqualTo(2),
            reason: 'a title and an explanation besides examples and promise',
          );
          if (locale.languageCode == 'ru') {
            expect(
              content.other.where(RegExp('[А-Яа-яЁё]').hasMatch).length,
              greaterThanOrEqualTo(2),
              reason: 'title and explanation are translated',
            );
          }
        },
      );

      testWidgets(
        '${locale.languageCode}: the notification banner shows the same '
        'examples and promise as the sheet',
        (tester) async {
          await _pump(
            tester,
            NotificationPermissionStatus.notDetermined,
            bannerAndRow: true,
            locale: locale,
          );
          final banner = find.byType(NotificationPermissionBanner);
          final inBanner = expectExplainContent(tester, banner, locale);

          await _openSheetFromRow(tester, locale);
          final inSheet = expectExplainContent(tester, explainSheet, locale);

          expect(inSheet.promise, inBanner.promise);
          expect(inSheet.examples, inBanner.examples);
        },
      );
    }

    testWidgets(
      '"Turn on" in the sheet asks the system within the tap, only once',
      (tester) async {
        final h = await _pump(
          tester,
          NotificationPermissionStatus.notDetermined,
          settingsTile: true,
        );
        h.local.permissionAfterRequest = NotificationPermissionStatus.granted;
        await _openSheetFromRow(tester, const Locale('en'));

        await tester.tap(sheetAction('Turn on'));
        // No frame yet: a deferred request loses the browser gesture.
        expect(h.local.requestPermissionCalls, 1);
        await tester.pumpAndSettle();

        expect(h.local.requestPermissionCalls, 1);
        expect(h.remote.registerCalls, 1);
        expect(explainSheet, findsNothing);
      },
    );

    for (final (answer, status) in [
      ('refused', NotificationPermissionStatus.denied),
      ('closed without an answer', NotificationPermissionStatus.notDetermined),
    ]) {
      testWidgets(
        'a system dialog $answer closes the sheet for good and registers '
        'nothing',
        (tester) async {
          final h = await _pump(
            tester,
            NotificationPermissionStatus.notDetermined,
            settingsTile: true,
          );
          h.local
            ..permissionAfterRequest = status
            ..permissionResult = const NotificationPermissions();
          await _openSheetFromRow(tester, const Locale('en'));

          await tester.tap(sheetAction('Turn on'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();

          expect(h.local.requestPermissionCalls, 1);
          expect(explainSheet, findsNothing);
          expect(h.remote.registerCalls, 0);
          expect(h.settings.notificationPromptDismissed, isFalse);
        },
      );
    }

    testWidgets(
      '"Not now" closes the sheet, is remembered, and the row still offers '
      '"Turn on"',
      (tester) async {
        final h = await _pump(
          tester,
          NotificationPermissionStatus.notDetermined,
          settingsTile: true,
        );
        await _openSheetFromRow(tester, const Locale('en'));

        await tester.tap(sheetAction('Not now'));
        await tester.pumpAndSettle();

        expect(explainSheet, findsNothing);
        expect(h.local.requestPermissionCalls, 0);
        expect(h.settings.notificationPromptDismissed, isTrue);
        expect(h.settings.pushNotificationsEnabled, isFalse);
        await _openSheetFromRow(tester, const Locale('en'));
      },
    );

    for (final (way, close) in <(String, Future<void> Function(WidgetTester))>[
      ('a tap outside', (tester) => tester.tapAt(const Offset(5, 5))),
      ('the system Back', (tester) => tester.binding.handlePopRoute()),
    ]) {
      testWidgets('closing the sheet by $way is not an answer', (tester) async {
        final h = await _pump(
          tester,
          NotificationPermissionStatus.notDetermined,
          settingsTile: true,
        );
        await _openSheetFromRow(tester, const Locale('en'));

        await close(tester);
        await tester.pumpAndSettle();

        expect(explainSheet, findsNothing);
        expect(h.local.requestPermissionCalls, 0);
        expect(h.settings.pushNotificationsEnabled, isFalse);
        expect(h.settings.notificationPromptDismissed, isFalse);
      });
    }

    testWidgets('unsupported: the row offers no "Turn on" and no sheet', (
      tester,
    ) async {
      await _pump(
        tester,
        NotificationPermissionStatus.unsupported,
        settingsTile: true,
      );
      expect(_allow, findsNothing);
      expect(explainSheet, findsNothing);
    });

    for (final status in [
      NotificationPermissionStatus.granted,
      NotificationPermissionStatus.unsupported,
    ]) {
      testWidgets(
        '${status.name}: neither banner nor row shows the explanation or '
        '"Turn on"',
        (tester) async {
          await _pump(tester, status, bannerAndRow: true);

          expect(_title, findsNothing);
          expect(_allow, findsNothing);
          expect(_notNow, findsNothing);
          expect(
            find.textContaining(
              RegExp(
                'sends? you a request|replies in your chat|accepts your offer',
                caseSensitive: false,
              ),
            ),
            findsNothing,
          );
          expect(explainSheet, findsNothing);
        },
      );
    }
  });
}

Future<void> _openSheetFromRow(WidgetTester tester, Locale locale) async {
  final allow = find.descendant(
    of: find.byType(NotificationPermissionDeviceTile),
    matching: find.text(lookupL10n(locale).notificationPromptAllow),
  );
  await tester.ensureVisible(allow);
  await tester.tap(allow);
  await tester.pumpAndSettle();
  expect(explainSheet, findsOneWidget);
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => _count++),
    child: Text('count $_count'),
  );
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  static const _accountId = 'Utest0000001';

  @override
  Stream<String> currentAccountChanges() => Stream.value(_accountId);

  @override
  Future<String> getCurrentAccountId() async => _accountId;
}

void _expectDevicePromptInstructions(String text, L10n l10n, Locale locale) {
  final russian = locale.languageCode == 'ru';
  expect(text, contains(l10n.notificationPromptAllow));
  expect(
    text,
    isNot(
      matches(
        russian
            ? RegExp(
                'браузер|адресн[а-яё]* строк|настройк[а-яё]* сайт|[«„“"]Разрешить[»“”"]',
                caseSensitive: false,
              )
            : RegExp(
                'browser|address bar|site settings|[“"]Allow[”"]',
                caseSensitive: false,
              ),
      ),
    ),
  );
  expect(
    text,
    matches(
      russian
          ? RegExp('устройств', caseSensitive: false)
          : RegExp(r'\bdevice\b', caseSensitive: false),
    ),
  );
  expect(
    text,
    matches(
      russian
          ? RegExp('запрос|подсказк|инструкц', caseSensitive: false)
          : RegExp('prompt|asks|instructions', caseSensitive: false),
    ),
  );
}
