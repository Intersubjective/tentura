import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/platform_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'noisy_wall_screen_support.dart';
import 'settings_reset_counters_support.dart';

class _SignedInAuth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _SettledSettings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(visibleVersion: 'test');

  @override
  Stream<SettingsState> get stream => const Stream.empty();

  @override
  Future<String?> tryGetCurrentAccountSeed() async => null;
}

class _RecordingLauncher extends UrlLauncherPlatform {
  final urls = <Uri>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    urls.add(Uri.parse(url));
    return true;
  }
}

void main() {
  for (final (language, english, path) in [
    for (final language in ['en', 'ru']) ...[
      (language, 'Privacy policy', '/privacy'),
      (language, 'AI assistant terms', '/terms/ai-assistants'),
    ],
  ]) {
    testWidgets('Settings in $language opens $english on the public origin', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final getIt = GetIt.I;
      final auth = _SignedInAuth();
      final settings = _SettledSettings();
      void register<T extends Object>(T service) {
        getIt.registerSingleton<T>(service);
        addTearDown(() async => getIt.unregister<T>());
      }

      register<AuthCubit>(auth);
      register<SettingsCubit>(settings);
      register<PlatformRepositoryPort>(PlatformRepository(log: Logger('test')));
      addTearDown(registerReconcilePortForScreenTest());
      addTearDown(registerNoisyWallForScreenTest());

      final launcher = _RecordingLauncher();
      final previous = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = previous);

      final navigation = PostJoinNavigationCubit();
      final router = RootRouter(Logger('test'), auth, settings, navigation);
      addTearDown(router.dispose);

      final locale = Locale(language);
      await tester.pumpWidget(
        MaterialApp.router(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => TenturaResponsiveScope(child: child!),
          routerConfig: router.config(
            deepLinkBuilder: (_) => const DeepLink.path(kPathSettings),
            includePrefixMatches: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(lookupL10n(locale).labelSettings), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Resolve the message from the real ARBs. Do not prescribe a generated
      // getter name or Russian wording, and do not accept inline translations.
      final label = _settingsLegalLabel(english, language);
      final row = find.text(label);
      expect(row, findsOneWidget, reason: 'Settings must show $label');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(launcher.urls, [Uri.parse(kServerName).resolve(path)]);
    });
  }
}

Map<String, Object?> _messages(String locale) =>
    jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
        as Map<String, Object?>;

String _settingsLegalLabel(String english, String language) {
  final englishMessages = _messages('en');
  final matchingKeys = englishMessages.entries
      .where(
        (entry) =>
            !entry.key.startsWith('@') &&
            entry.value is String &&
            (entry.value! as String).trim().toLowerCase() ==
                english.toLowerCase(),
      )
      .map((entry) => entry.key)
      .toList();
  expect(matchingKeys, isNotEmpty, reason: 'Add an l10n message for $english');

  final settingsFiles = Directory('lib/features/settings/ui')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));
  final l10nReferences = RegExp(r'\bl10n\.(\w+)');
  final settingsKeys = {
    for (final file in settingsFiles)
      for (final match in l10nReferences.allMatches(file.readAsStringSync()))
        match[1],
  };
  final usedKeys = matchingKeys.where(settingsKeys.contains);
  expect(
    usedKeys,
    hasLength(1),
    reason: 'Settings must use the l10n message for $english',
  );
  final label = _messages(language)[usedKeys.single];
  expect(
    label,
    isA<String>().having((text) => text.trim(), 'label', isNotEmpty),
  );
  if (language == 'ru') {
    expect(
      label,
      matches(RegExp('[А-Яа-яЁё]')),
      reason: 'An explicit Russian translation',
    );
  }
  return label! as String;
}
