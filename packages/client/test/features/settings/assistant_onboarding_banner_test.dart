@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';

import '../../support/assistant_onboarding_catalog.dart';
import '../../support/assistant_onboarding_copy.dart';
import '../../support/localized_copy_source.dart';
import '../credentials/connected_assistants_test_support.dart';

void main() {
  for (final locale in assistantDiscoveryLocales) {
    final language = locale.languageCode;
    accessWidgetTest(
      'first home after registration offers localized, skippable onboarding ($language)',
      (tester, app) async {
        await _register(tester, app, locale: locale);
        final en = _catalog('en');
        final local = _catalog(language);
        final title = localizedOnboardingTitle(en, local);
        if (language == 'ru') expect(title, isNot(onboardingTitleEn));
        expect(find.text(title, findRichText: true), findsOneWidget);
        final explanation = localizedOnboardingExplanation(
          en,
          local,
          translated: language == 'ru',
        );
        expect(find.text(explanation, findRichText: true), findsOneWidget);
        expectNoDirectCopyLiteral(title);
        expectNoDirectCopyLiteral(explanation);
        expect(onboardingLater(ru: language == 'ru'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  accessWidgetTest('Later stores a device dismissal and hides the home offer', (
    tester,
    app,
  ) async {
    await _register(tester, app);
    final title = find.text(onboardingTitleEn, findRichText: true);
    expect(title, findsOneWidget);
    expect(await _deviceDismissed(tester), isFalse);
    await tapAccessControl(tester, onboardingLater());
    expect(title, findsNothing);
    expect(await _deviceDismissed(tester), isTrue);

    await app.stop();
    await app.start(path: kPathHome);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(title, findsNothing);
    expect(await _deviceDismissed(tester), isTrue);
  });

  for (final locale in assistantDiscoveryLocales) {
    final language = locale.languageCode;
    accessWidgetTest(
      'the banner close control, when offered, also stores dismissal ($language)',
      (tester, app) async {
        await _register(tester, app, locale: locale);
        final title = find.text(
          localizedOnboardingTitle(_catalog('en'), _catalog(language)),
          findRichText: true,
        );
        expect(title, findsOneWidget);
        final close = onboardingClose(ru: language == 'ru').hitTestable();
        // Later alone is also a valid skippable banner. When a close control
        // is exposed, exercise that control rather than falling back to Later.
        final dismiss = close.evaluate().isNotEmpty
            ? close
            : onboardingLater(ru: language == 'ru');
        expect(await _deviceDismissed(tester), isFalse);
        await tapAccessControl(tester, dismiss);
        expect(title, findsNothing);
        expect(await _deviceDismissed(tester), isTrue);
      },
    );
  }

  accessWidgetTest('resuming in Settings does not undo a device dismissal', (
    tester,
    app,
  ) async {
    await _register(tester, app);
    expect(find.text(onboardingTitleEn, findRichText: true), findsOneWidget);
    expect(await _deviceDismissed(tester), isFalse);
    await tapAccessControl(tester, onboardingLater());
    expect(await _deviceDismissed(tester), isTrue);

    await _settings(tester, app);
    await tapAccessControl(tester, onboardingResume());
    expect(find.text(onboardingPromptEn, findRichText: true), findsOneWidget);
    expect(await _deviceDismissed(tester), isTrue);
  });

  accessWidgetTest(
    'a returning account can resume but is not offered onboarding on home',
    (
      tester,
      app,
    ) async {
      await app.signInExisting();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text(onboardingTitleEn, findRichText: true), findsNothing);
      await _settings(tester, app);
      await tapAccessControl(tester, onboardingResume());
      expect(find.text(onboardingPromptEn, findRichText: true), findsOneWidget);
    },
  );

  accessWidgetTest('an existing active assistant is recognized when resuming', (
    tester,
    app,
  ) async {
    const assistant = 'Orchard Studio';
    app.server.addGrant(assistantGrant(name: assistant));
    await app.signInExisting();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text(onboardingTitleEn, findRichText: true), findsNothing);
    await _settings(tester, app);
    await tapAccessControl(tester, onboardingResume());
    expect(
      app.server.reads,
      greaterThan(0),
      reason: 'read the real grants query',
    );
    expect(
      find.textContaining(
        RegExp(
          '^(?:$assistant (?:is )?already connected|Already connected[: ·—]+$assistant)[.!]?\$',
          caseSensitive: false,
        ),
        findRichText: true,
      ),
      findsOneWidget,
      reason: 'the resume view names the fixture grant in its connected status',
    );
  });
}

Future<void> _register(
  WidgetTester tester,
  AccessApp app, {
  Locale locale = const Locale('en'),
}) async {
  app.server.signedIn = false;
  await app.start(path: kPathSignIn, locale: locale);
  await app.registerWithoutInvite();
  expect(find.byType(HomeScreen), findsOneWidget);
}

Future<void> _settings(WidgetTester tester, AccessApp app) async {
  unawaited(app.router.push<void>(SettingsRoute()));
  await settleAccessScreen(tester);
  expect(find.byType(SettingsScreen), findsOneWidget);
}

Map<String, Object?> _catalog(String language) =>
    decodeOnboardingCatalog(File('l10n/app_$language.arb').readAsStringSync());

// Read the actual hint device flag through SettingsRepository. Merely storing
// an unrelated boolean or updating transient cubit state cannot satisfy this.
Future<bool> _deviceDismissed(WidgetTester tester) async {
  bool? dismissed;
  Object? queryError;
  await tester.runAsync(() async {
    final settings = GetIt.I<SettingsRepositoryPort>();
    unawaited(
      settings.getAssistantConnectionHintDismissed().then<void>(
        (value) => dismissed = value,
        onError: (Object error) => queryError = error,
      ),
    );
  });
  for (var attempt = 0; attempt < 100; attempt++) {
    if (queryError case final error?) {
      throw StateError('Reading dismissal: $error');
    }
    if (dismissed case final result?) return result;
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  fail('The dismissal flag did not load from SettingsRepository');
}
