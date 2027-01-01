import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

import '../../support/phone_surface.dart';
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
  for (final (surface, settingsTile, opensExplanation, scope) in [
    ('setup banner', false, false, find.byType(NotificationPermissionBanner)),
    (
      'device settings row',
      true,
      false,
      find.byType(NotificationPermissionDeviceTile),
    ),
    ('permission explanation', true, true, explainSheet),
  ]) {
    testWidgets(
      'the $surface does not tell desktop users to tap',
      (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(requestsDesktop);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const locale = Locale('en');
        await _pump(
          tester,
          NotificationPermissionStatus.notDetermined,
          settingsTile: settingsTile,
          inBrowserTab: true,
        );
        if (opensExplanation) await _openSheetFromRow(tester, locale);

        expect(scope, findsOneWidget);
        expect(descendantOf(scope, _allow).hitTestable(), findsOneWidget);
        final text = tester
            .widgetList<RichText>(descendantOf(scope, find.byType(RichText)))
            .map((paragraph) => paragraph.text.toPlainText())
            .join('\n');
        expect(text, isNot(matches(RegExp(r'\btap\b', caseSensitive: false))));
      },
    );
  }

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
                      'ответят в обсуждении запроса',
                      'примут ваше предложение',
                    ]
                  : [
                      'sends you a request',
                      'replies in a request discussion',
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
  // reply in a request discussion, your offer accepted.
  testWidgets('banner body names all three things that will be sent', (
    tester,
  ) async {
    await _pump(tester, NotificationPermissionStatus.notDetermined);
    for (final item in [
      'sends you a request',
      'replies in a request discussion',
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
      'ответят в обсуждении запроса',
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
                'sends? you a request|replies in a request discussion|accepts your offer',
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

  _browserHelpTests();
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

const _locales = [Locale('en'), Locale('ru')];

const _chromeDesktop =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';
const _chromeMac =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const _chromeAndroid =
    'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
const _edge =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0';
const _firefoxDesktop =
    'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0';
const _firefoxMac =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 '
    'Firefox/133.0';
const _firefoxAndroid =
    'Mozilla/5.0 (Android 14; Mobile; rv:133.0) Gecko/133.0 Firefox/133.0';
const _safariMac =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
    '(KHTML, like Gecko) Version/17.4 Safari/605.1.15';
const _iphoneSafari =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 '
    'Safari/604.1';
// A Home Screen web app on iOS reports no "Safari" token.
const _iphoneHomeScreen =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
const _iphoneChrome =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.0.0 Mobile/15E148 '
    'Safari/604.1';
const _iphoneFirefox =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/133.0 Mobile/15E148 '
    'Safari/605.1.15';
const _iphoneEdge =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 EdgiOS/131.0 '
    'Mobile/15E148 Safari/604.1';
const _unknownBrowser = 'Mozilla/5.0 (X11; Linux x86_64) SomethingElse/1.0';

/// The device and browser a person is on, and what each help text must say.
class _Env {
  const _Env(this.name, this.userAgent, {this.installed = false});

  final String name;
  final String userAgent;
  final bool installed;
}

const _chromeEnvs = [
  _Env('desktop Chrome', _chromeDesktop),
  _Env('Chrome on a Mac', _chromeMac),
  _Env('Android Chrome', _chromeAndroid),
  _Env('Edge', _edge),
];
const _firefoxEnvs = [
  _Env('desktop Firefox', _firefoxDesktop),
  _Env('Firefox on a Mac', _firefoxMac),
];
const _safariEnv = _Env('Safari on a Mac', _safariMac);
const _iphoneAppEnv = _Env(
  'the installed iPhone app',
  _iphoneHomeScreen,
  installed: true,
);
const _iphoneTabEnv = _Env('iPhone Safari', _iphoneSafari);

RegExp _re(String pattern) =>
    RegExp(pattern, caseSensitive: false, unicode: true);

// Phrases each help must contain, in this order.
List<RegExp> _chromeSteps(Locale locale) => locale.languageCode == 'ru'
    ? [_re('настройк[а-яё]* сайта'), _re('разреш')]
    : [_re('site settings'), _re(r'\bAllow')];
List<RegExp> _firefoxSteps(Locale locale) => locale.languageCode == 'ru'
    ? [_re('значок[^\n]*разрешени'), _re('блокиров|запрет')]
    : [_re('permissions? icon|icon[^\n]*permissions?'), _re('block')];
List<RegExp> _safariSteps(Locale locale) => locale.languageCode == 'ru'
    ? [
        _re('Safari'),
        _re('Настройки'),
        _re('(веб-)?сайты'),
        _re('Уведомления'),
        _re('разреш'),
      ]
    : [
        _re('Safari'),
        _re('Settings'),
        _re('Websites'),
        _re('Notifications'),
        _re('allow'),
      ];
List<RegExp> _iphoneAppSteps(Locale locale) => locale.languageCode == 'ru'
    ? [
        _re('Настройки'),
        _re('Уведомления'),
        _re('Tentura|Тентур'),
        _re('разреш|допуск|включ'),
      ]
    : [
        _re('Settings'),
        _re('Notifications'),
        _re('Tentura'),
        _re('allow|turn on'),
      ];
List<RegExp> _homeScreenSteps(Locale locale) => locale.languageCode == 'ru'
    ? [
        _re('Поделиться'),
        _re('на (главный )?экран'),
        _re('откройте'),
        _re('включ|разреш'),
      ]
    : [
        _re(r'\bShare\b'),
        _re('Add to Home Screen'),
        _re(r'\bopen\b'),
        _re('turn[^\n]*on|enable|allow'),
      ];

/// Text that belongs to one kind of help only.
final _addressBar = _re('address bar|адресн');
final _homeScreen = _re('Home Screen|на (главный )?экран|экран[а-яё]* .?Домой');
final _siteSettings = _re('site settings|настройк[а-яё]* сайта');
final _firefoxOnly = _re('permissions? icon|значок разрешени');
final _safariOnly = _re('Websites|веб-сайты');
final _anyHelp = _re(
  [
    'Home Screen',
    'site settings',
    'address bar',
    'Websites',
    'Settings ›',
    'permissions? icon',
    'на (главный )?экран',
    'настройк[а-яё]* сайта',
    'адресн',
    'веб-сайты',
    'Настройки ›',
    'значок разрешени',
  ].join('|'),
);

/// The paragraphs a person reads under [of], in order, without the titles.
List<String> _paragraphs(WidgetTester tester, Finder of, Locale locale) {
  final l10n = lookupL10n(locale);
  final titles = {
    l10n.notificationPermissionDeviceTitle,
    l10n.notificationSettings,
  };
  return [
    for (final text in tester.widgetList<RichText>(
      find.descendant(of: of, matching: find.byType(RichText)),
    ))
      for (final line in text.text.toPlainText().split('\n'))
        // Skips icon glyphs and bare step numbers or bullets.
        if (RegExp(r'\p{L}', unicode: true).hasMatch(line) &&
            !titles.contains(line.trim()))
          line.trim(),
  ];
}

final _row = find.byType(NotificationPermissionDeviceTile);
final _notice = find.byType(NotificationPermissionBanner);

/// The settings row and the Finish setup notice on a phone.
Future<_Harness> _pumpPhone(
  WidgetTester tester,
  NotificationPermissionStatus status,
  _Env env, {
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = kPhoneSurface
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  FcmCubit.debugAsksOnLoad = false;
  addTearDown(() => FcmCubit.debugAsksOnLoad = null);
  final h = _Harness(status);
  h.local
    ..browserUserAgent = env.userAgent
    ..isInstalledWebApp = env.installed;
  addTearDown(h.cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NotificationPermissionBanner(cubit: h.cubit),
                NotificationPermissionDeviceTile(cubit: h.cubit),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return h;
}

void _expectInOrder(List<String> paragraphs, List<RegExp> phrases) {
  final text = paragraphs.join('\n');
  var from = 0;
  for (final phrase in phrases) {
    final match = phrase.allMatches(text, from).firstOrNull;
    expect(
      match,
      isNotNull,
      reason: '"${phrase.pattern}" missing or out of order in: $text',
    );
    from = match!.end;
  }
}

/// The step lines. A lead line introducing them ends with a colon and is not a
/// step.
List<String> _steps(List<String> paragraphs) => [
  if (paragraphs.isNotEmpty && !paragraphs.first.endsWith(':'))
    paragraphs.first,
  ...paragraphs.skip(1),
];

/// Steps are separate lines, at most three of them.
void _expectShortSteps(List<String> paragraphs, {int atLeast = 1}) {
  expect(
    _steps(paragraphs).length,
    inInclusiveRange(atLeast, 3),
    reason: '$paragraphs',
  );
}

void _expectLanguage(List<String> paragraphs, Locale locale) {
  final cyrillic = RegExp('[А-Яа-яЁё]');
  // A line made of product names only needs no translation.
  final names = RegExp('Tentura|Safari|iPhone|Chrome|Firefox|Edge');
  final letters = RegExp(r'\p{L}', unicode: true);
  if (locale.languageCode == 'ru') {
    final worded = paragraphs
        .where((p) => letters.hasMatch(p.replaceAll(names, '')))
        .toList();
    expect(worded, isNotEmpty, reason: '$paragraphs');
    expect(worded.where((p) => !cyrillic.hasMatch(p)), isEmpty);
  } else {
    expect(paragraphs.where(cyrillic.hasMatch), isEmpty);
  }
}

void _expectNothingCutOff(WidgetTester tester, Finder of) {
  expect(tester.takeException(), isNull);
  final texts = find.descendant(of: of, matching: find.byType(RichText));
  for (final element in texts.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final text = paragraph.text.toPlainText();
    expect(paragraph.didExceedMaxLines, isFalse, reason: text);
    final left = paragraph.localToGlobal(Offset.zero).dx;
    expect(left, greaterThanOrEqualTo(0), reason: text);
    expect(
      left + paragraph.size.width,
      lessThanOrEqualTo(kPhoneSurface.width),
      reason: text,
    );
  }
}

/// No way to turn notifications on from [of], whatever widget would offer it.
void _expectNoAction(Finder of, Locale locale) {
  expect(
    find.descendant(of: of, matching: find.byType(TenturaTextAction)),
    findsNothing,
  );
  for (final label in {
    lookupL10n(locale).notificationPromptAllow,
    'Turn on',
  }) {
    expect(
      find.descendant(of: of, matching: find.text(label)),
      findsNothing,
      reason: label,
    );
  }
}

/// The notice's help for a refusal: what follows its "blocked" sentence.
List<String> _noticeRefusalHelp(
  WidgetTester tester,
  Finder notice,
  Locale locale,
) {
  final paragraphs = _paragraphs(tester, notice, locale);
  final blocked = lookupL10n(locale).setupNotificationsBlocked;
  expect(paragraphs.join('\n'), contains(blocked));
  return paragraphs.where((p) => p != blocked).toList();
}

void _browserHelpTests() {
  final refused =
      <
        ({
          _Env env,
          List<RegExp> Function(Locale) steps,
          List<RegExp> never,
          int atLeast,
        })
      >[
        for (final env in _chromeEnvs)
          (
            env: env,
            steps: _chromeSteps,
            never: [_firefoxOnly, _safariOnly, _homeScreen, _re('Tentura ›')],
            atLeast: 2,
          ),
        for (final env in _firefoxEnvs)
          (
            env: env,
            steps: _firefoxSteps,
            never: [_siteSettings, _safariOnly, _homeScreen],
            atLeast: 2,
          ),
        (
          env: _safariEnv,
          steps: _safariSteps,
          never: [
            _addressBar,
            _siteSettings,
            _firefoxOnly,
            _homeScreen,
            _re('icon|значок'),
          ],
          atLeast: 1,
        ),
        (
          env: _iphoneAppEnv,
          steps: _iphoneAppSteps,
          never: [
            _addressBar,
            _siteSettings,
            _firefoxOnly,
            _safariOnly,
            _homeScreen,
          ],
          atLeast: 1,
        ),
      ];

  group('Notification settings row after a refusal', () {
    for (final locale in _locales) {
      for (final c in refused) {
        testWidgets(
          '${locale.languageCode}: ${c.env.name} gets its own short steps and '
          'no Turn on, uncut on a phone',
          (tester) async {
            final h = await _pumpPhone(
              tester,
              NotificationPermissionStatus.denied,
              c.env,
              locale: locale,
            );
            final l10n = lookupL10n(locale);
            final help = _paragraphs(tester, _row, locale);

            _expectShortSteps(help, atLeast: c.atLeast);
            _expectInOrder(help, c.steps(locale));
            _expectLanguage(help, locale);
            final text = help.join('\n');
            for (final other in c.never) {
              expect(text, isNot(matches(other)));
            }
            expect(text, isNot(contains(l10n.notificationPermissionBlocked)));
            expect(
              text,
              isNot(contains(l10n.notificationPermissionBlockedApp)),
            );
            _expectNoAction(_row, locale);
            _expectNothingCutOff(tester, _row);
            expect(h.local.requestPermissionCalls, 0);
          },
        );
      }

      for (final env in const [
        _Env('an unknown browser', _unknownBrowser),
        _Env('an installed desktop app', _chromeDesktop, installed: true),
        _Env('an installed Android app', _chromeAndroid, installed: true),
        _Env('an installed Mac Safari app', _safariMac, installed: true),
        _Env('an unknown installed app', _unknownBrowser, installed: true),
      ]) {
        testWidgets(
          '${locale.languageCode}: ${env.name} keeps the general text',
          (tester) async {
            await _pumpPhone(
              tester,
              NotificationPermissionStatus.denied,
              env,
              locale: locale,
            );
            final l10n = lookupL10n(locale);

            expect(_paragraphs(tester, _row, locale), [
              if (env.installed)
                l10n.notificationPermissionBlockedApp
              else
                l10n.notificationPermissionBlocked,
            ]);
            _expectNoAction(_row, locale);
            _expectNothingCutOff(tester, _row);
          },
        );
      }
    }
  });

  group('Finish setup notice after a refusal', () {
    for (final locale in _locales) {
      for (final c in refused) {
        testWidgets(
          '${locale.languageCode}: ${c.env.name} refusing replaces Turn on '
          'with the same steps as the settings row',
          (tester) async {
            final h = await _pumpPhone(
              tester,
              NotificationPermissionStatus.notDetermined,
              c.env,
              locale: locale,
            );
            h.local
              ..permissionAfterRequest = NotificationPermissionStatus.denied
              ..permissionResult = const NotificationPermissions();
            final l10n = lookupL10n(locale);

            await tester.tap(
              find.descendant(
                of: _notice,
                matching: find.text(l10n.notificationPromptAllow),
              ),
            );
            await tester.pumpAndSettle();

            final help = _noticeRefusalHelp(tester, _notice, locale);
            final rowSteps = _steps(_paragraphs(tester, _row, locale));
            expect(rowSteps, isNotEmpty);
            _expectInOrder(help, [
              for (final step in rowSteps) _re(RegExp.escape(step)),
            ]);
            _expectInOrder(help, c.steps(locale));
            _expectNoAction(_notice, locale);
            _expectNothingCutOff(tester, _notice);
            expect(h.local.requestPermissionCalls, 1);
            expect(h.remote.registerCalls, 0);
            expect(explainSheet, findsNothing);
          },
        );
      }

      for (final env in const [
        _Env('an unknown browser', _unknownBrowser),
        _Env('an installed desktop app', _chromeDesktop, installed: true),
        _Env('an installed Android app', _chromeAndroid, installed: true),
        _Env('an installed Mac Safari app', _safariMac, installed: true),
        _Env('an unknown installed app', _unknownBrowser, installed: true),
      ]) {
        testWidgets(
          '${locale.languageCode}: ${env.name} refusing shows no '
          'per-browser steps',
          (tester) async {
            final h = await _pumpPhone(
              tester,
              NotificationPermissionStatus.notDetermined,
              env,
              locale: locale,
            );
            h.local
              ..permissionAfterRequest = NotificationPermissionStatus.denied
              ..permissionResult = const NotificationPermissions();
            final l10n = lookupL10n(locale);

            await tester.tap(
              find.descendant(
                of: _notice,
                matching: find.text(l10n.notificationPromptAllow),
              ),
            );
            await tester.pumpAndSettle();

            final general = env.installed
                ? l10n.notificationPermissionBlockedApp
                : l10n.notificationPermissionBlocked;
            final otherGeneral = env.installed
                ? l10n.notificationPermissionBlocked
                : l10n.notificationPermissionBlockedApp;
            expect(_paragraphs(tester, _row, locale), [general]);
            final help = _noticeRefusalHelp(
              tester,
              _notice,
              locale,
            ).join('\n');
            expect(help, isNot(contains(otherGeneral)));
            // The notice may repeat the row's general text, nothing more
            // specific.
            final beyondGeneral = help.replaceAll(general, '');
            expect(beyondGeneral, isNot(matches(_anyHelp)));
            expect(beyondGeneral, isNot(matches(_re('Safari|Tentura ›'))));
            _expectNoAction(_notice, locale);
            _expectNothingCutOff(tester, _notice);
            expect(h.local.requestPermissionCalls, 1);
            expect(h.remote.registerCalls, 0);
            expect(explainSheet, findsNothing);
          },
        );
      }
    }
  });

  group('iPhone Safari without the Home Screen app', () {
    for (final locale in _locales) {
      testWidgets(
        '${locale.languageCode}: notice and row explain Add to Home Screen '
        'first, in order, uncut on a phone',
        (tester) async {
          final h = await _pumpPhone(
            tester,
            NotificationPermissionStatus.unsupported,
            _iphoneTabEnv,
            locale: locale,
          );
          final l10n = lookupL10n(locale);

          for (final place in [_notice, _row]) {
            final help = _paragraphs(tester, place, locale);
            _expectShortSteps(help, atLeast: 3);
            _expectInOrder(help, _homeScreenSteps(locale));
            _expectLanguage(help, locale);
            expect(
              help.join('\n'),
              isNot(contains(l10n.setupNotificationsUnsupported)),
            );
            _expectNoAction(place, locale);
            _expectNothingCutOff(tester, place);
          }
          expect(h.local.requestPermissionCalls, 0);
        },
      );
    }
  });

  group('Notifications unsupported elsewhere', () {
    for (final locale in _locales) {
      for (final env in const [
        ..._chromeEnvs,
        ..._firefoxEnvs,
        _Env('desktop Safari', _safariMac),
        _Env('Android Firefox', _firefoxAndroid),
        _Env('an unknown browser', _unknownBrowser),
        _Env('an installed desktop app', _chromeDesktop, installed: true),
        _Env('an installed Android app', _chromeAndroid, installed: true),
        _Env('iOS Chrome', _iphoneChrome),
        _Env('iOS Firefox', _iphoneFirefox),
        _Env('iOS Edge', _iphoneEdge),
        _iphoneAppEnv,
      ]) {
        testWidgets(
          '${locale.languageCode}: ${env.name} shows only the unsupported '
          'reason in notice and row',
          (tester) async {
            final h = await _pumpPhone(
              tester,
              NotificationPermissionStatus.unsupported,
              env,
              locale: locale,
            );
            final reason = lookupL10n(locale).setupNotificationsUnsupported;

            for (final place in [_notice, _row]) {
              expect(_paragraphs(tester, place, locale), [reason]);
              _expectNoAction(place, locale);
              _expectNothingCutOff(tester, place);
            }
            expect(h.local.requestPermissionCalls, 0);
          },
        );
      }
    }
  });

  group('No notification help when none is needed', () {
    const envs = [
      _Env('desktop Chrome', _chromeDesktop),
      _Env('desktop Firefox', _firefoxDesktop),
      _Env('Safari on a Mac', _safariMac),
      _iphoneTabEnv,
      _iphoneAppEnv,
    ];
    for (final env in envs) {
      testWidgets('granted on ${env.name} shows nothing', (tester) async {
        await _pumpPhone(tester, NotificationPermissionStatus.granted, env);
        for (final place in [_notice, _row]) {
          expect(
            _paragraphs(tester, place, const Locale('en')),
            isEmpty,
          );
        }
      });

      testWidgets('not asked yet on ${env.name} only offers Turn on', (
        tester,
      ) async {
        await _pumpPhone(
          tester,
          NotificationPermissionStatus.notDetermined,
          env,
        );
        for (final place in [_notice, _row]) {
          expect(
            _paragraphs(tester, place, const Locale('en')).join('\n'),
            isNot(matches(_anyHelp)),
          );
          expect(
            find.descendant(
              of: place,
              matching: find.text(
                lookupL10n(const Locale('en')).notificationPromptAllow,
              ),
            ),
            findsOneWidget,
          );
        }
      });
    }
  });

  group('Finish setup sheet on a phone', () {
    setUpRequestsTitleTests();

    for (final locale in _locales) {
      for (final (state, status, env, steps) in [
        (
          'refused',
          NotificationPermissionStatus.denied,
          _chromeEnvs[2],
          _chromeSteps,
        ),
        (
          'iPhone Safari without the app',
          NotificationPermissionStatus.unsupported,
          _iphoneTabEnv,
          _homeScreenSteps,
        ),
        (
          'unsupported',
          NotificationPermissionStatus.unsupported,
          const _Env('iOS Chrome', _iphoneChrome),
          null,
        ),
      ]) {
        testWidgets(
          '${locale.languageCode}: $state shows its help uncut, without '
          'adding to the chip count',
          (tester) async {
            final fcm = await mountRequestsWithSetup(
              tester,
              permission: status,
              locale: locale,
              size: kPhoneSurface,
              browserUserAgent: env.userAgent,
            );
            expectSetupCount(1);
            await openSetup(tester);
            final help = _paragraphs(tester, _notice, locale);

            if (steps == null) {
              expect(help, [
                lookupL10n(locale).setupNotificationsUnsupported,
              ]);
            } else {
              _expectInOrder(help, steps(locale));
              _expectLanguage(help, locale);
            }
            _expectNoAction(_notice, locale);
            _expectNothingCutOff(tester, _notice);
            expect(fcm.local.requestPermissionCalls, 0);
          },
        );
      }

      testWidgets(
        '${locale.languageCode}: refusing inside the open sheet shows the '
        'steps there',
        (tester) async {
          final fcm = await mountRequestsWithSetup(
            tester,
            locale: locale,
            size: kPhoneSurface,
            browserUserAgent: _chromeAndroid,
          );
          fcm.local
            ..permissionAfterRequest = NotificationPermissionStatus.denied
            ..permissionResult = const NotificationPermissions();
          await openSetup(tester);
          final turnOn = setupAction(
            lookupL10n(locale).notificationPromptAllow,
          );
          await tester.ensureVisible(turnOn);
          await tester.pumpAndSettle();
          final modalsBefore = setupPanel.evaluate().length;

          await tester.tap(turnOn);
          await tester.pumpAndSettle();

          _expectInOrder(
            _noticeRefusalHelp(tester, _notice, locale),
            _chromeSteps(locale),
          );
          _expectNoAction(_notice, locale);
          _expectNothingCutOff(tester, _notice);
          expect(setupPanel.evaluate().length, modalsBefore);
          expect(fcm.local.requestPermissionCalls, 1);
        },
      );
    }
  });
}
