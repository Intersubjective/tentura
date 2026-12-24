@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/notification/data/service/fcm_service.dart';
import 'package:tentura/features/notification/domain/port/direct_notification_probe_port.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'connected_assistants_test_support.dart';

const _copy = [
  (
    locale: Locale('en'),
    access: 'Sign-ins and access',
    assistants: 'Connected assistants',
  ),
  (
    locale: Locale('ru'),
    access: 'Входы и доступы',
    assistants: 'Подключённые ассистенты',
  ),
];

void main() {
  accessMalformedResponseWidgetTest(
    'Settings reports a malformed account response and leaves no pending request timers',
    (tester, app) async {
      const locale = Locale('ru');
      await app.start(path: kPathHome, locale: locale);
      unawaited(app.router.push<void>(SettingsRoute()));
      await settleAccessScreen(tester);
      expectDiscoveryPhone(tester, find.byType(SettingsScreen));
      expect(app.server.reads, greaterThan(0));
      _expectHintBesideAccessEntry(
        tester,
        locale,
        AssistantDiscoveryMessage.hint.localized(locale),
      );
      final errorShown = find
          .byType(SnackBar)
          .hitTestable()
          .evaluate()
          .isNotEmpty;
      expect(await app.router.maybePop(), isTrue);
      await settleAccessScreen(tester);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      return errorShown;
    },
  );

  group('Assistant connection hint', () {
    for (final locale in assistantDiscoveryLocales) {
      accessWidgetTest(
        'the hint is beside Sign-ins and access and dismisses on a ${locale.languageCode} phone',
        (tester, app) async {
          await app.start(path: kPathSettings, locale: locale);
          expectDiscoveryPhone(tester, find.byType(SettingsScreen));
          expect(
            app.server.reads,
            greaterThan(0),
            reason: 'Settings checks grant availability',
          );
          final label = AssistantDiscoveryMessage.hint.localized(locale);
          _expectHintBesideAccessEntry(tester, locale, label);
          await _dismissHint(tester, locale, find.text(label));
          expect(_accessEntry(locale), findsOneWidget);
        },
      );
    }

    accessWidgetTest(
      'dismissal survives leaving Settings and restarting the app',
      (
        tester,
        app,
      ) async {
        const locale = Locale('en');
        await app.start(path: kPathSettings);
        final label = AssistantDiscoveryMessage.hint.localized(locale);
        _expectHintBesideAccessEntry(tester, locale, label);
        expect(await _storedHintDismissal(tester), isFalse);
        await _dismissHint(tester, locale, find.text(label));

        // Settings has maintainState: false; opening the access screen unmounts
        // it. Confirm the API still works before returning to Settings.
        await tapAccessControl(tester, _accessEntry(locale));
        expect(find.byType(CredentialsScreen), findsOneWidget);
        expect(
          accessSectionHeading(lookupL10n(locale).connectedAssistants),
          findsOneWidget,
        );
        await app.router.maybePop();
        await settleAccessScreen(tester);
        expect(_accessEntry(locale), findsOneWidget);
        expect(find.text(label), findsNothing);

        expect(await _storedHintDismissal(tester), isTrue);

        // New DI graph and widget tree; AccessApp retains its device directory.
        await app.stop();
        await app.start(path: kPathSettings);
        expect(
          await _storedHintDismissal(tester),
          isTrue,
          reason: 'the new app instance reads the dismissed device flag',
        );
        await settleAccessScreen(tester);
        expect(_accessEntry(locale), findsOneWidget);
        expect(find.text(label), findsNothing);
      },
    );

    accessWidgetTest(
      'a rejected grant query hides the hint and assistant access',
      (
        tester,
        app,
      ) async {
        const locale = Locale('en');
        app.server.agentApiAvailable = false;
        await app.start(path: kPathSettings);
        expect(_accessEntry(locale), findsOneWidget);
        expect(
          app.server.reads,
          greaterThan(0),
          reason: 'Settings handled the grant query failure',
        );
        expect(
          find.text(AssistantDiscoveryMessage.hint.localized(locale)),
          findsNothing,
        );

        await tapAccessControl(tester, _accessEntry(locale));
        expect(find.byType(CredentialsScreen), findsOneWidget);
        expect(find.textContaining(credentialEmailAddress), findsOneWidget);
        expect(
          accessSectionHeading(lookupL10n(locale).connectedAssistants),
          findsNothing,
        );
      },
    );

    accessWidgetTest(
      'only Settings shows the hint, without push or local notifications',
      (tester, app) async {
        const locale = Locale('en');
        final notifications = NotificationRequests();
        await app.start(path: kPathHome, notifications: notifications);
        expect(GetIt.I<DirectNotificationProbePort>(), same(notifications));
        expect(GetIt.I<FcmService>(), same(notifications));

        void expectNoNotifications() {
          expect(notifications.calls, isEmpty);
          expect(app.server.notificationSends, 0);
        }

        expect(find.byType(HomeScreen), findsOneWidget);
        final hint = find.text(
          AssistantDiscoveryMessage.hint.localized(locale),
        );
        expect(hint, findsNothing);
        expectNoNotifications();

        unawaited(app.router.push<void>(SettingsRoute()));
        await settleAccessScreen(tester);
        // Positive control: this account is eligible, unlike the feature-off test.
        expect(hint, findsOneWidget);
        expectNoNotifications();
        await _dismissHint(tester, locale, hint);
        expectNoNotifications();

        await app.router.maybePop();
        await settleAccessScreen(tester);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(hint, findsNothing);
        expectNoNotifications();
      },
    );

    for (final locale in assistantDiscoveryLocales) {
      test(
        'the ${locale.languageCode} catalog defines the discovery labels',
        () {
          final language = locale.languageCode;
          final guide = AssistantDiscoveryMessage.guide.localized(locale);
          final hint = AssistantDiscoveryMessage.hint.localized(locale);
          expect(
            guide,
            language == 'en'
                ? 'How to connect an assistant'
                : 'Как подключить ассистента',
          );
          expect(
            hint.toLowerCase(),
            contains(
              language == 'en'
                  ? 'connect an assistant'
                  : 'подключить ассистента',
            ),
          );
          final messages = _messages(language);
          final l10n = lookupL10n(locale);
          for (final (key, value) in [
            ('copyToClipboard', l10n.copyToClipboard),
            ('beaconRoomCopiedToClipboard', l10n.beaconRoomCopiedToClipboard),
            ('buttonDismiss', l10n.buttonDismiss),
          ]) {
            expect(messages[key], value, reason: '$key in $language');
            expect(value.trim(), isNotEmpty, reason: '$key in $language');
          }
        },
      );
    }
  });

  for (final copy in _copy) {
    accessWidgetTest(
      'Settings opens the existing access screen in ${copy.locale}',
      (
        tester,
        app,
      ) async {
        await app.start(
          path: kPathSettings,
          locale: copy.locale,
          grants: [assistantGrant()],
        );
        expect(find.byType(SettingsScreen), findsOneWidget);
        final initialRoutes = app.router.stackData
            .map((route) => route.name)
            .toList();

        await tapAccessControl(
          tester,
          find.widgetWithText(TenturaMenuTile, copy.access),
        );

        final screen = find.byType(CredentialsScreen);
        expect(screen, findsOneWidget);
        expect(
          find.descendant(
            of: screen,
            matching: find.widgetWithText(AppBar, copy.access),
          ),
          findsOneWidget,
        );
        expect(
          accessSectionHeading(lookupL10n(copy.locale).signInMethodsYours),
          findsOneWidget,
        );
        expect(find.textContaining(credentialEmailAddress), findsOneWidget);
        expect(accessSectionHeading(copy.assistants), findsOneWidget);
        expect(app.router.stackData.map((route) => route.name), [
          ...initialRoutes,
          CredentialsRoute.name,
        ]);
        expect(
          app.router.routes
              .where((route) => route.path == kPathSignInMethods)
              .map((route) => route.page.name),
          [CredentialsRoute.name],
        );
        expect(
          app.router.routes.where(
            (route) => RegExp(
              'connected.?assistants|assistant.?grants',
              caseSensitive: false,
            ).hasMatch('${route.page.name} ${route.path}'),
          ),
          isEmpty,
        );
      },
    );
  }

  test(
    'English and Russian catalogs share the messages used for assistant access',
    () {
      final en = _messages('en');
      final ru = _messages('ru');
      for (final (english, russian) in [
        (_copy.first.access, _copy.last.access),
        (_copy.first.assistants, _copy.last.assistants),
      ]) {
        final keys = en.keys.where((key) => en[key] == english);
        expect(keys, isNotEmpty, reason: 'English catalog contains "$english"');
        for (final key in keys) {
          expect(ru[key], russian, reason: 'Russian translation of "$key"');
        }
      }

      final catalogKeys = {...en.keys, ...ru.keys};
      // Include feature-prefixed messages before they have a caller, plus
      // messages the credentials UI uses under more general names.
      final featureKeys = {
        ...catalogKeys.where(
          RegExp(
            '^(signInsAndAccess|connectedAssistant|assistant|agentGrant)',
            caseSensitive: false,
          ).hasMatch,
        ),
        ..._credentialsMessageReferences().where(catalogKeys.contains),
      };
      expect(
        en.keys.toSet().intersection(featureKeys),
        featureKeys,
        reason: 'English defines each access and assistant message',
      );
      expect(
        ru.keys.toSet().intersection(featureKeys),
        featureKeys,
        reason: 'Russian defines each access and assistant message',
      );
    },
  );
}

Iterable<String> _credentialsMessageReferences() sync* {
  final ui = Directory('lib/features/credentials/ui');
  final l10nGetter = RegExp(r'\bl10n\.(\w+)');
  final generatedDart = RegExp(r'\.(g|freezed|gr|config|schema)\.dart$');
  for (final file in ui.listSync(recursive: true).whereType<File>()) {
    if (!file.path.endsWith('.dart') || generatedDart.hasMatch(file.path)) {
      continue;
    }
    for (final getter in l10nGetter.allMatches(file.readAsStringSync())) {
      yield getter.group(1)!;
    }
  }
}

Map<String, Object?> _messages(String locale) => {
  for (final entry
      in (jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
              as Map<String, dynamic>)
          .entries)
    if (!entry.key.startsWith('@')) entry.key: entry.value,
};

// Exercise the real, DI-registered SettingsRepository through its port. The
// dynamic call lets this test compile before the new device-flag API exists.
Future<bool?> _storedHintDismissal(WidgetTester tester) =>
    tester.runAsync<bool>(() async {
      final dynamic repository = GetIt.I<SettingsRepositoryPort>();
      try {
        final read =
            // ignore: avoid_dynamic_calls
            repository.getAssistantConnectionHintDismissed() as Future<bool>;
        return await read.timeout(const Duration(seconds: 5));
      } on NoSuchMethodError {
        fail('SettingsRepository cannot read the assistant hint dismissal');
      }
    });

Finder _accessEntry(Locale locale) =>
    find.widgetWithText(TenturaMenuTile, lookupL10n(locale).signInsAndAccess);

void _expectHintBesideAccessEntry(
  WidgetTester tester,
  Locale locale,
  String message,
) {
  expect(find.byType(SettingsScreen), findsOneWidget);
  final tile = _accessEntry(locale);
  expect(tile, findsOneWidget);
  final accountGroup = find.ancestor(
    of: tile,
    matching: find.byType(TenturaMenuGroup),
  );
  final hint = find.descendant(of: accountGroup, matching: find.text(message));
  expect(
    hint,
    findsOneWidget,
    reason: 'the hint is in the account group with Sign-ins and access',
  );
  final tileRect = tester.getRect(tile);
  final hintRect = tester.getRect(hint);
  final gap =
      (hintRect.top - tileRect.bottom).clamp(0, double.infinity) +
      (tileRect.top - hintRect.bottom).clamp(0, double.infinity);
  expect(
    gap,
    lessThan(tileRect.height),
    reason: 'the hint is next to the entry',
  );
}

Future<void> _dismissHint(
  WidgetTester tester,
  Locale locale,
  Finder hint,
) async {
  final label = lookupL10n(locale).buttonDismiss;
  final tooltip = find.byTooltip(label);
  final dismiss = tooltip.evaluate().isNotEmpty ? tooltip : find.text(label);
  expect(hint, findsOneWidget);
  await tapVisibleDiscoveryControl(tester, dismiss, settle: false);
  await tester.pump();
  expect(
    hint,
    findsNothing,
    reason: 'dismiss hides the hint on the next frame',
  );
  await settleAccessScreen(tester);
}
