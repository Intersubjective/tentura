@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/assistant_onboarding_catalog.dart';
import '../../support/assistant_onboarding_copy.dart';
import '../../support/localized_copy_source.dart';
import '../credentials/connected_assistants_test_support.dart';

const _en = Locale('en');

void main() {
  for (final locale in assistantDiscoveryLocales) {
    final ru = locale.languageCode == 'ru';
    accessWidgetTest(
      'copy writes the complete ${locale.languageCode} prompt and confirms it',
      (tester, app) async {
        final clipboard = _recordClipboard(tester);
        await app.start(path: kPathSettings, locale: locale);
        await tapAccessControl(tester, onboardingResume(ru: ru));
        final expected = localizedOnboardingPrompt(
          _catalog('en'),
          _catalog(locale.languageCode),
          ru: ru,
        );
        expect(find.text(expected, findRichText: true), findsOneWidget);
        expect(clipboard, isEmpty);
        await tapAccessControl(tester, onboardingCopyPrompt(ru: ru));
        expect(clipboard, [expected]);
        expectNoDirectCopyLiteral(expected.split('. ').first);
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: onboardingCopiedConfirmation(ru: ru),
          ),
          findsOneWidget,
        );
      },
    );
  }

  accessWidgetTest('assistant-specific steps show the existing connector URL', (
    tester,
    app,
  ) async {
    final clipboard = _recordClipboard(tester);
    final l10n = lookupL10n(_en);
    await app.start(path: kPathSettings);
    unawaited(app.router.push<void>(CredentialsRoute()));
    await settleAccessScreen(tester);
    expect(find.byType(CredentialsScreen), findsOneWidget);
    await tapAccessControl(tester, find.text(l10n.copyToClipboard));
    expect(clipboard, [serverAbsoluteUri('/mcp').toString()]);
    final connector = clipboard.single;
    expect(find.text(l10n.assistantGrantConnect(connector)), findsOneWidget);
    expect(await app.router.maybePop(), isTrue);
    await settleAccessScreen(tester);

    await tapAccessControl(tester, onboardingResume());
    await tapAccessControl(
      tester,
      find.textContaining(RegExp(r'^(Claude|claude\.ai)$'), findRichText: true),
    );
    expect(find.textContaining(connector, findRichText: true), findsWidgets);
    final claudeSteps = find.textContaining(
      RegExp(
        r'\b(Connectors|Customize)\b.*\b(Add|custom)\b',
        caseSensitive: false,
        dotAll: true,
      ),
      findRichText: true,
    );
    expect(claudeSteps, findsWidgets);
    await _chooseAssistant(tester, 'Claude Code');
    expect(find.textContaining(connector, findRichText: true), findsWidgets);
    expect(
      find.textContaining(
        RegExp('claude mcp add', caseSensitive: false),
        findRichText: true,
      ),
      findsWidgets,
      reason:
          'Claude Code uses terminal steps rather than the web connector menu',
    );
  });

  // The runner supplies a configured URL by default; the second run
  // explicitly overrides the compile-time define with an empty value.
  if (assistantConnectionHelpUri == null) {
    accessWidgetTest('the onboarding guide link is hidden without a URL', (
      tester,
      app,
    ) async {
      final launcher = _RecordingLauncher();
      await app.start(path: kPathSettings, platformRepository: launcher);
      await tapAccessControl(tester, onboardingResume());
      expect(
        onboardingCopyPrompt(),
        findsOneWidget,
        reason: 'onboarding is open',
      );
      expect(find.text(lookupL10n(_en).assistantConnectionGuide), findsNothing);
      expect(launcher.opened, isEmpty);
    });
  } else {
    accessWidgetTest(
      'the onboarding guide link opens the configured URI',
      (
        tester,
        app,
      ) async {
        final launcher = _RecordingLauncher();
        await app.start(path: kPathSettings, platformRepository: launcher);
        await tapAccessControl(tester, onboardingResume());
        final guide = find.text(lookupL10n(_en).assistantConnectionGuide);
        final configured = assistantConnectionHelpUri;
        expect(
          configured,
          isNotNull,
          reason: 'run with the configured test build',
        );
        expect(launcher.opened, isEmpty);
        await tapAccessControl(tester, guide);
        expect(launcher.opened, [configured]);
      },
    );
  }

  accessWidgetTest(
    'manual setup opens the existing person form without writing or sending',
    (
      tester,
      app,
    ) async {
      await app.start(path: kPathSettings);
      await tapAccessControl(tester, onboardingResume());
      final l10n = lookupL10n(_en);
      final createTitle = find.text(l10n.personCreateTitle);
      expect(createTitle, findsNothing);
      final before = List<String>.of(app.server.mutations);

      await tapAccessControl(tester, onboardingManualSetup());

      expect(createTitle, findsOneWidget);
      expect(find.text(l10n.personCreateAddToMap), findsOneWidget);
      expect(
        app.server.mutations,
        before,
        reason: 'opening setup must not mutate',
      );
    },
  );

  for (final locale in assistantDiscoveryLocales) {
    final ru = locale.languageCode == 'ru';
    accessWidgetTest(
      'an unsupported assistant offers copy and manual help, not verification (${locale.languageCode})',
      (tester, app) async {
        await app.start(path: kPathSettings, locale: locale);
        await tapAccessControl(tester, onboardingResume(ru: ru));
        final guidance = onboardingFallbackGuidance(ru: ru);
        expect(guidance, findsNothing);
        await tapAccessControl(tester, onboardingUnsupportedAssistant(ru: ru));
        expect(guidance, findsOneWidget);
        final prompt = localizedOnboardingPrompt(
          _catalog('en'),
          _catalog(locale.languageCode),
          ru: ru,
        );
        expect(find.text(prompt, findRichText: true), findsOneWidget);
        expect(onboardingCopyPrompt(ru: ru), findsOneWidget);
        expect(onboardingManualSetup(ru: ru), findsOneWidget);
        expect(
          find.text(lookupL10n(locale).assistantGrantVerified),
          findsNothing,
        );
        expect(onboardingConnectionClaim(ru: ru), findsNothing);
      },
    );
  }
}

Map<String, Object?> _catalog(String language) =>
    decodeOnboardingCatalog(File('l10n/app_$language.arb').readAsStringSync());

Future<void> _chooseAssistant(WidgetTester tester, String label) =>
    tapAccessControl(tester, find.text(label, findRichText: true));

List<String> _recordClipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

final class _RecordingLauncher extends Fake implements PlatformRepositoryPort {
  final opened = <Uri>[];

  @override
  Future<String> getAppVersion() async => '1.0.0';

  @override
  Future<void> launchUri(Uri uri) async => opened.add(uri);

  @override
  Future<void> launchUserLink(Uri uri) async => opened.add(uri);
}
