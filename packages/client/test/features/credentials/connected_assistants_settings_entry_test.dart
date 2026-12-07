@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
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
