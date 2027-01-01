@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
// Redirect the federated path provider to this test's temporary app directory.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The federated plugin provides an in-memory backend for widget tests.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// Keep the same platform store when the test restarts the app.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:tentura/app/di/di_current.config.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../data/service/_session_account_test_harness.dart';
import '../../support/profile_navigation_finders.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import '../../support/phone_surface.dart';
import '../../support/settings_switch_semantics_expectations.dart';
import '../my_work/requests_setup_test_support.dart';
import '../my_work/requests_title_test_support.dart';
import '../notification/fcm_case_test.dart' show FakeFcmLocal;

const _accountId = 'Uviewer000001';
const _contactId = 'Ucontact00001';
const _settingTitle = "People who have my email can see I'm on Tentura";
const _query = 'emailDiscoverability';
const _mutation = 'emailDiscoverabilitySet';
const _dismissedQuery = 'emailDiscoverabilityExplainerDismissed';
const _dismissMutation = 'emailDiscoverabilityExplainerDismiss';

void main() {
  for (final inSetup in [false, true]) {
    testWidgets(
      'email discoverability is one operable switch in ${inSetup ? 'My Work setup' : 'Settings'}',
      (tester) async {
        final app = EmailPrivacyTestApp.create(tester, enabled: false);
        await _usePhoneViewport(tester);
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await app.start(
          path: inSetup ? kPathMyWork : kPathSettings,
          locale: locale,
          // Leave another setup choice open so the panel remains after answering.
          notificationPermission: inSetup
              ? NotificationPermissionStatus.notDetermined
              : null,
        );
        await app.waitForEmail();
        if (inSetup) await openSetup(tester);
        final surface = inSetup
            ? _setupEmail()
            : find.byType(EmailDiscoverabilityControl);
        final name = inSetup
            ? l10n.emailDiscoverabilityExplainerTitle
            : l10n.settingsEmailDiscoverability;
        final label = find.descendant(of: surface, matching: find.text(name));
        final control = _inlineSwitch(surface);
        await tester.ensureVisible(control);
        await _settle(tester);
        SemanticsNode verify(bool value) => expectSingleNamedSwitch(
          tester,
          control: control,
          label: label,
          name: name,
          value: value,
        );
        activateSwitchSemantics(tester, verify(false));
        await _settle(tester);
        expect(app.server.writes, [true]);
        verify(true);
      },
    );
  }

  group('Email discoverability in Requests setup', () {
    for (final populated in [true, false]) {
      testWidgets(
        'no inline email explainer on the ${populated ? 'populated' : 'empty'} list',
        (tester) async {
          final app = EmailPrivacyTestApp.create(tester, enabled: false);
          app.server.populated = populated;
          await _usePhoneViewport(tester);
          await app.start();
          final desk = await app.waitForDesk();
          expect(
            desk.visibleCards.map((card) => card.beacon.title),
            populated ? [_wireRequestTitle] : isEmpty,
          );
          await app.waitForEmail();
          expect(app.server.reads, greaterThan(0));
          expect(setupPanel, findsNothing);
          final requests = find.byType(MyWorkScreen);
          final l10n = L10n.of(tester.element(requests))!;
          // The explainer's body distinguishes the retired prompt from a
          // plain settings tile. The tile alone is not an explainer.
          expect(
            descendantOf(
              requests,
              find.text(l10n.emailDiscoverabilityExplainerBody),
            ),
            findsNothing,
          );
        },
      );
    }

    for (final enabled in [false, true]) {
      for (final notify in [false, true]) {
        testWidgets(
          'saved email ${enabled ? 'on' : 'off'} still counts until switched with notifications ${notify ? 'unanswered' : 'resolved'}',
          (tester) async {
            final app = EmailPrivacyTestApp.create(tester, enabled: enabled);
            app.server.rawQueryResponse =
                '{"data":{"emailDiscoverability":$enabled}}';
            await _usePhoneViewport(tester);
            await app.start(
              notificationPermission: notify
                  ? NotificationPermissionStatus.notDetermined
                  : NotificationPermissionStatus.unsupported,
            );
            await app.waitForEmail();
            final hydrated = GetIt.I<EmailDiscoverabilityCubit>().state!;
            expect(hydrated.enabled, enabled);
            expect(hydrated.explainerDismissed, isFalse);
            expect(app.server.queryResponseBodies, isNotEmpty);
            expect(
              app.server.queryResponseBodies,
              everyElement(app.server.rawQueryResponse),
            );
            expect(app.server.writes, isEmpty);
            // A saved setting is not itself an answered setup choice.
            expectSetupCount(notify ? 2 : 1);
            await openSetup(tester);
            final control = descendantOf(
              descendantOf(
                setupPanel,
                find.byType(EmailDiscoverabilityControl),
              ),
              find.byType(Switch),
            );
            expect(_switchValue(tester, control), enabled);
            expect(
              app.server.writes,
              isEmpty,
              reason: 'Opening setup does not answer the email choice',
            );
            await _tap(tester, control);
            expect(app.server.writes, [!enabled]);
            // The mutation changed the server value while all reads still
            // report the old value. Read the confirmed value on Account even
            // if the setup panel closes when the last choice is answered.
            if (setupPanel.evaluate().isNotEmpty) {
              expect(_switchValue(tester, control), !enabled);
              Navigator.of(tester.element(setupPanel)).pop();
              await _settle(tester);
            }
            expectSetupCount(notify ? 1 : 0);
            await app.openSettings();
            expect(_switchValue(tester, _settingsSwitch()), !enabled);
          },
        );
      }
    }

    testWidgets(
      'a saved email explainer dismissal contributes nothing to setup',
      (tester) async {
        final app = EmailPrivacyTestApp.create(tester, enabled: false);
        await _usePhoneViewport(tester);
        await app.start(
          notificationPermission: NotificationPermissionStatus.notDetermined,
          emailDismissed: true,
        );
        await app.waitForEmail();
        expect(app.server.reads, greaterThan(0));
        expectSetupCount(1);
      },
    );
  });

  group('Email explainer dismissal belongs to the account on the server', () {
    testWidgets(
      'a confirmed email choice clears its setup reminder without a second write',
      (tester) async {
        final app = EmailPrivacyTestApp.create(tester, enabled: true);
        app.server.rejectSeparateDismissal = true;
        await _usePhoneViewport(tester);
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await app.start(
          locale: locale,
          notificationPermission: NotificationPermissionStatus.notDetermined,
        );
        await app.waitForEmail();
        expectSetupCount(2);
        final panel = await openSetup(tester);
        final card = _setupEmail();
        final control = _inlineSwitch(card);
        expect(
          _texts(tester, card),
          contains(l10n.emailDiscoverabilityExplainerBody),
        );
        expect(_switchValue(tester, control), isTrue);

        await _tap(tester, control);
        expect(app.server.writes, [false]);
        expect(app.server.explainerDismissed, isTrue);
        expect(
          app.server.dismissMutations,
          isZero,
          reason: 'The setting mutation already saved the dismissal',
        );
        if (panel.evaluate().isNotEmpty) {
          Navigator.of(tester.element(panel)).pop();
          await _settle(tester);
        }
        expectSetupCount(1);
        await app.openSettings();
        expect(
          _switchValue(
            tester,
            _inlineSwitch(find.byType(EmailDiscoverabilityControl)),
          ),
          isFalse,
        );
      },
    );

    for (final enabled in [false, true]) {
      testWidgets(
        'an account that already answered is not asked in a fresh browser (saved ${enabled ? 'on' : 'off'})',
        (tester) async {
          final app = EmailPrivacyTestApp.create(tester, enabled: enabled);
          // Answered earlier (for example at sign-up); this browser has no
          // local preferences at all.
          app.server.explainerDismissed = true;
          await _usePhoneViewport(tester);
          await app.start(
            notificationPermission: NotificationPermissionStatus.notDetermined,
          );
          await app.waitForEmail();
          expect(
            GetIt.I<EmailDiscoverabilityCubit>().state!.explainerDismissed,
            isTrue,
          );
          expect(
            app.server.dismissalReads,
            greaterThan(0),
            reason: 'dismissal must be loaded from the server field',
          );
          expectSetupCount(1);
        },
      );
    }

    testWidgets(
      'a stale local dismissal flag does not hide the question when the server says not answered',
      (tester) async {
        final app = EmailPrivacyTestApp.create(tester, enabled: true);
        // Left over in this browser by an older build.
        await SharedPreferencesAsync().setBool(
          'emailDiscoverability:explainerDismissed:$_accountId',
          true,
        );
        expect(app.server.explainerDismissed, isFalse);
        await _usePhoneViewport(tester);
        await app.start(
          notificationPermission: NotificationPermissionStatus.notDetermined,
        );
        await app.waitForEmail();
        expect(
          GetIt.I<EmailDiscoverabilityCubit>().state!.explainerDismissed,
          isFalse,
        );
        expectSetupCount(2);
      },
    );

    testWidgets('an account that never answered still sees the question', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await _usePhoneViewport(tester);
      await app.start(
        notificationPermission: NotificationPermissionStatus.notDetermined,
      );
      await app.waitForEmail();
      expect(
        GetIt.I<EmailDiscoverabilityCubit>().state!.explainerDismissed,
        isFalse,
      );
      expectSetupCount(2);
    });

    testWidgets(
      'answering in one browser stops the question in another browser',
      (tester) async {
        final app = EmailPrivacyTestApp.create(tester, enabled: true);
        await _usePhoneViewport(tester);
        await app.start(
          notificationPermission: NotificationPermissionStatus.notDetermined,
        );
        await app.waitForEmail();
        final panel = await openSetup(tester);
        await _tap(tester, _inlineSwitch(_setupEmail()));
        expect(app.server.writes, [false]);
        Navigator.of(tester.element(panel)).pop();
        await _settle(tester);

        await app.stop();
        // A different browser: same account on the server, empty local store.
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        await app.start(
          notificationPermission: NotificationPermissionStatus.notDetermined,
        );
        await app.waitForEmail();
        expect(
          GetIt.I<EmailDiscoverabilityCubit>().state!.explainerDismissed,
          isTrue,
        );
        expectSetupCount(1);
      },
    );
  });

  group('Email discoverability in Settings → Account', () {
    testWidgets('shows on from the server query', (tester) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start(path: kPathSettings);

      expect(_switchValue(tester, _settingsSwitch()), isTrue);
      expect(app.server.reads, greaterThan(0));
      expect(app.server.writes, isEmpty);
    });

    testWidgets('shows off from a raw GraphQL false response', (tester) async {
      const body = '{"data":{"emailDiscoverability":false}}';
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      app.server.rawQueryResponse = body;

      // The route resolves its real repository and cubit through app DI.
      // The fixture replaces HTTP, so the switch can only get this answer
      // from the production GraphQL client and its response mapping.
      await app.start(path: kPathSettings);

      expect(_switchValue(tester, _settingsSwitch()), isFalse);
      expect(app.server.queryResponseBodies, isNotEmpty);
      expect(app.server.queryResponseBodies, everyElement(body));
      expect(app.server.writes, isEmpty);
    });

    testWidgets('writes off from the tile and writes on from its switch', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start(path: kPathSettings);
      final control = _settingsSwitch();

      expect(_switchValue(tester, control), isTrue);
      await _tap(tester, find.text(_settingTitle));
      expect(app.server.writes, [false]);
      expect(_switchValue(tester, control), isFalse);

      await _tap(tester, control);
      expect(app.server.writes, [false, true]);
      expect(_switchValue(tester, control), isTrue);
    });

    testWidgets('shows the mutation answer to each request to turn off', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      // Hold every query at the initial value. Only the mutation can tell
      // the tile that the second request was accepted.
      app.server.rawQueryResponse = '{"data":{"emailDiscoverability":true}}';
      await app.start(path: kPathSettings);
      final control = _settingsSwitch();
      expect(_switchValue(tester, control), isTrue);

      app.server.mutationAnswer = true;
      await _tap(tester, control);

      expect(app.server.writes, [false]);
      expect(_switchValue(tester, control), isTrue);

      app.server.mutationAnswer = false;
      await _tap(tester, control);

      expect(app.server.writes, [false, false]);
      expect(_switchValue(tester, control), isFalse);
    });
  });

  group('Email discoverability in the signed-in setup panel', () {
    for (final enabled in [true, false]) {
      testWidgets(
        'explains the setting with its switch ${enabled ? 'on' : 'off'}',
        (
          tester,
        ) async {
          final app = EmailPrivacyTestApp.create(tester, enabled: enabled);
          await app.start();

          await openSetup(tester);
          final card = _setupEmail();
          expect(card, findsOneWidget);
          expect(_explanation(tester, card), isNotEmpty);
          expect(_switchValue(tester, _inlineSwitch(card)), enabled);
          expect(app.server.reads, greaterThan(0));
        },
      );
    }

    testWidgets('changing the setup switch updates the Account setting', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start();
      final panel = await openSetup(tester);
      final control = _inlineSwitch(_setupEmail());

      expect(_switchValue(tester, control), isTrue);
      await _tap(tester, control);
      expect(app.server.writes, [false]);
      expect(_switchValue(tester, control), isFalse);
      Navigator.of(tester.element(panel)).pop();
      await _settle(tester);

      await app.openSettings();
      expect(_switchValue(tester, _settingsSwitch()), isFalse);
    });

    testWidgets('returning to a rebuilt Home keeps unanswered email setup', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start();
      expectSetupCount(1);
      await app.rebuildHomeFromSettings();
      expectSetupCount(1);
      expect(setupPanel, findsNothing);
    });

    testWidgets('answering email setup survives Home rebuild and app restart', (
      tester,
    ) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start();
      expectSetupCount(1);
      final panel = await openSetup(tester);
      await _tap(tester, _inlineSwitch(_setupEmail()));
      expect(app.server.writes, [false]);
      Navigator.of(tester.element(panel)).pop();
      await _settle(tester);
      expectSetupCount(0);

      await app.rebuildHomeFromSettings();
      expectSetupCount(0);

      await app.stop();
      await app.start();
      await app.waitForEmail();
      expectSetupCount(0);
      expect(setupPanel, findsNothing);
      expect(GetIt.I<EmailDiscoverabilityCubit>().state?.enabled, isFalse);
    });
  });

  testWidgets('Account without a seed starts with sign-in methods', (
    tester,
  ) async {
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    final app = EmailPrivacyTestApp.create(tester, enabled: true);
    await _usePhoneViewport(tester);
    await app.start(path: kPathSettings, locale: locale);
    await app.waitForEmail();
    expect(app.server.reads, greaterThan(0));

    final card = find.descendant(
      of: _settingsAccount(locale),
      matching: find.byType(Card),
    );
    final signIn = _settingsTile(l10n.signInsAndAccess, locale: locale);
    expect(signIn, findsOneWidget);
    expect(_settingsTile(l10n.showSeed, locale: locale), findsNothing);
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(of: signIn, matching: find.text(l10n.signInsAndAccess)),
    );
    expect(title.didExceedMaxLines, isFalse);

    final firstDivider = find
        .descendant(
          of: card,
          matching: find.byType(Divider),
        )
        .first;
    expect(
      tester.getTopLeft(firstDivider).dy,
      tester.getBottomLeft(signIn).dy,
      reason: 'The first divider belongs below the first visible row',
    );
  });

  testWidgets('Account shows Russian email privacy copy at 375 × 667', (
    tester,
  ) async {
    final app = EmailPrivacyTestApp.create(tester, enabled: true);
    await app.start(path: kPathSettings);

    final englishTile = _settingsTile(_settingTitle);
    final tileCopy = _texts(tester, englishTile);
    final englishSubtitle = _settingsSubtitle(tester, englishTile);
    final subtitleCopy = englishSubtitle == null
        ? null
        : _texts(tester, englishSubtitle);

    await app.stop();
    await _usePhoneViewport(tester);
    await app.start(path: kPathSettings, locale: const Locale('ru'));

    final en = _catalog('en');
    final ru = _catalog('ru');
    final titles = _translationsOf(_settingTitle, en, ru);
    final russianTitle = titles.singleWhere(
      (title) => _settingsTile(
        title,
        locale: const Locale('ru'),
      ).evaluate().isNotEmpty,
      orElse: () => fail(
        'Account does not show a Russian translation of the setting title',
      ),
    );
    final russianTile = _settingsTile(russianTitle, locale: const Locale('ru'));
    expect(tileCopy, contains(_settingTitle));
    _expectTranslatedText(tester, russianTile, tileCopy, en, ru);

    final russianSubtitle = _settingsSubtitle(tester, russianTile);
    if (subtitleCopy == null) {
      expect(russianSubtitle, isNull);
    } else {
      expect(subtitleCopy, isNotEmpty, reason: 'Account renders its subtitle');
      expect(
        russianSubtitle,
        isNotNull,
        reason: 'Account has a Russian subtitle',
      );
      _expectTranslatedText(tester, russianSubtitle!, subtitleCopy, en, ru);
    }
  });

  testWidgets(
    'Setup shows the localized email title and explanation at 375 × 667',
    (tester) async {
      final app = EmailPrivacyTestApp.create(tester, enabled: true);
      await app.start();
      await openSetup(tester);
      final english = _texts(tester, _setupEmail());
      final l10n = lookupL10n(const Locale('en'));
      expect(
        english,
        containsAll([
          l10n.emailDiscoverabilityExplainerTitle,
          l10n.emailDiscoverabilityExplainerBody,
        ]),
      );

      await app.stop();
      await _usePhoneViewport(tester);
      await app.start(locale: const Locale('ru'));
      await openSetup(tester);
      final russian = _setupEmail();
      expect(russian, findsOneWidget);
      _expectTranslatedText(
        tester,
        russian,
        english,
        _catalog('en'),
        _catalog('ru'),
      );
    },
  );
}

Future<void> _usePhoneViewport(WidgetTester tester) async {
  await usePhoneSurface(tester);
  tester.view
    ..physicalSize = kPhoneSurface
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder _settingsAccount(Locale locale) => find.byWidgetPredicate(
  (widget) =>
      widget is TenturaMenuGroup &&
      widget.title == lookupL10n(locale).settingsSectionAccount,
  description: 'the Settings Account section',
);

Finder _settingsTile(String title, {Locale locale = const Locale('en')}) =>
    find.descendant(
      of: _settingsAccount(locale),
      matching: find.widgetWithText(ListTile, title),
    );

Finder _settingsSwitch() => find.descendant(
  of: _settingsTile(_settingTitle),
  matching: find.byType(Switch),
);

Finder? _settingsSubtitle(WidgetTester tester, Finder tile) {
  if (tile.evaluate().isEmpty) return null;
  expect(tile, findsOneWidget);
  final subtitle = tester.widget<ListTile>(tile).subtitle;
  return subtitle == null ? null : find.byWidget(subtitle);
}

Finder _setupEmail() => descendantOf(
  setupPanel,
  find.byType(EmailDiscoverabilityControl),
);

Finder _inlineSwitch(Finder card) => find.descendant(
  of: card,
  matching: find.byType(Switch),
);

bool _switchValue(WidgetTester tester, Finder control) {
  expect(control, findsOneWidget);
  return tester.widget<Switch>(control).value;
}

List<String> _texts(WidgetTester tester, Finder scope) => tester
    .widgetList<Text>(
      find.descendant(of: scope, matching: find.byType(Text), matchRoot: true),
    )
    .map((text) => text.data ?? text.textSpan!.toPlainText())
    .toList();

// The card explains the effect separately from the switch's setting label.
Iterable<String> _explanation(WidgetTester tester, Finder card) =>
    _texts(tester, card).where(
      (text) =>
          text != _settingTitle &&
          text.contains('Tentura') &&
          RegExp(r'\be-?mail\b', caseSensitive: false).hasMatch(text) &&
          RegExp(
            r'\b(see|find|know|check|match|tell|discover)\b',
            caseSensitive: false,
          ).hasMatch(text),
    );

Map<String, Object?> _catalog(String locale) =>
    (jsonDecode(File('l10n/app_$locale.arb').readAsStringSync()) as Map)
        .cast<String, Object?>();

Set<String> _translationsOf(
  String english,
  Map<String, Object?> en,
  Map<String, Object?> ru,
) {
  final keys = en.keys.where(
    (key) => !key.startsWith('@') && en[key] == english,
  );
  expect(keys, isNotEmpty, reason: '$english is in app_en.arb');
  final translations = keys
      .map((key) => ru[key])
      .whereType<String>()
      .where((text) => RegExp('[А-Яа-яЁё]').hasMatch(text))
      .toSet();
  expect(
    translations,
    isNotEmpty,
    reason: '$english is translated in app_ru.arb',
  );
  for (final copy in [english, ...translations]) {
    expect(copy.toLowerCase(), isNot(matches(RegExp('phantom|фантом'))));
  }
  return translations;
}

void _expectTranslatedText(
  WidgetTester tester,
  Finder surface,
  List<String> englishCopy,
  Map<String, Object?> en,
  Map<String, Object?> ru,
) {
  final rendered = _texts(tester, surface);
  final translationsByText = {
    for (final english in englishCopy)
      english: _translationsOf(english, en, ru),
  };
  final translatedCopy = translationsByText.values.expand((copy) => copy);
  expect(rendered, everyElement(isNot(isIn(englishCopy))));
  expect(rendered, everyElement(isIn(translatedCopy)));
  for (final MapEntry(key: english, value: translations)
      in translationsByText.entries) {
    final localized = find.descendant(
      of: surface,
      matchRoot: true,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            translations.contains(
              widget.data ?? widget.textSpan!.toPlainText(),
            ),
        description: 'rendered Russian translation of "$english"',
      ),
    );
    expect(localized, findsWidgets);
    for (final text in tester.renderObjectList<RenderParagraph>(localized)) {
      expect(text.didExceedMaxLines, isFalse, reason: english);
      expect(text.size.width, lessThanOrEqualTo(kPhoneSurface.width));
    }
  }
}

Future<void> _settle(WidgetTester tester) async {
  // Advance route transitions without waiting for unrelated repeating
  // animations elsewhere in the signed-in shell.
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  // Lay out the scrolled position before hit testing it.
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}

class EmailPrivacyTestApp {
  EmailPrivacyTestApp._(this.tester, this.server);

  factory EmailPrivacyTestApp.create(
    WidgetTester tester, {
    required bool enabled,
  }) {
    final dir = Directory.systemTemp.createTempSync('email-privacy-test-');
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final previousPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(
      () => SharedPreferencesAsyncPlatform.instance = previousPreferences,
    );
    final previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestDirectories(dir.path);
    addTearDown(() => PathProviderPlatform.instance = previousPathProvider);
    const location = MethodChannel('flutter.baseflow.com/geolocator');
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(location, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(location, null));
    PackageInfo.setMockInitialValues(
      appName: 'Tentura',
      packageName: 'tentura',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final app = EmailPrivacyTestApp._(tester, EmailPrivacyTestServer(enabled));
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(app.stop);
    return app;
  }

  final WidgetTester tester;
  final EmailPrivacyTestServer server;
  RootRouter? _router;
  bool _initialized = false;

  Future<MyWorkState> waitForDesk() async {
    final desk = tester.element(find.byType(MyWorkScreen)).read<MyWorkCubit>();
    for (
      var attempt = 0;
      attempt < 100 && !desk.state.firstLoadDone;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(desk.state.loadError, isNull);
    expect(desk.state.firstLoadDone, isTrue);
    return desk.state;
  }

  Future<void> waitForEmail() async {
    final email = GetIt.I<EmailDiscoverabilityCubit>();
    for (var attempt = 0; attempt < 100 && email.state == null; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(email.state, isNotNull);
    await _settle(tester);
  }

  Future<void> start({
    NotificationPermissionStatus? notificationPermission,
    bool emailDismissed = false,
    String path = kPathMyWork,
    Locale locale = const Locale('en'),
  }) async {
    if (emailDismissed) server.explainerDismissed = true;
    if (notificationPermission != null) {
      final previous = FcmCubit.debugAsksOnLoad;
      addTearDown(() => FcmCubit.debugAsksOnLoad = previous);
      FcmCubit.debugAsksOnLoad = false;
      GetIt.I.registerSingleton<FcmLocalRepositoryPort>(
        FakeFcmLocal()..status = notificationPermission,
      );
    }
    await tester.runAsync(() async {
      final getIt = GetIt.I;
      _initialized = true;
      getIt
        ..registerSingleton<RealtimeSocketFactory>(NoopRealtimeSocketFactory())
        ..skipDoubleRegistration = true;
      try {
        await http.runWithClient(
          () => getIt
              .init(environment: 'dev')
              .timeout(const Duration(seconds: 15)),
          () => MockClient((request) async => server.respond(request)),
        );
      } finally {
        getIt.skipDoubleRegistration = false;
      }
      // Startup also fills the unrelated contact cache. Let it finish before
      // any test can unmount and close the database.
      final contacts = getIt<ContactsCase>();
      if (contacts.nameOf(_contactId) == null) {
        await contacts.changes
            .firstWhere((_) => contacts.nameOf(_contactId) != null)
            .timeout(const Duration(seconds: 5));
      }
      await contacts.refresh().timeout(const Duration(seconds: 5));
      await getIt<SettingsCubit>().setIntroEnabled(false);
      if (notificationPermission != null) {
        final fcm = getIt<FcmCubit>();
        if (fcm.state.permissionStatus != notificationPermission) {
          await fcm.stream
              .firstWhere(
                (state) => state.permissionStatus == notificationPermission,
              )
              .timeout(const Duration(seconds: 5));
        }
      }
      final orientation = getIt<HomeOrientationPreferencesPort>();
      await orientation.setActivated(userId: _accountId);
      await orientation.setOrientationDismissed(userId: _accountId);
      _router = getIt<RootRouter>();
    });
    expect(GetIt.I<AuthCubit>().state.currentAccountId, _accountId);
    final router = _router!;
    await tester.pumpWidget(
      MaterialApp.router(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(path),
          includePrefixMatches: false,
        ),
        builder: (context, child) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: GetIt.I<ScreenCubit>()),
            BlocProvider.value(value: GetIt.I<AuthCubit>()),
            BlocProvider.value(value: GetIt.I<SettingsCubit>()),
            BlocProvider.value(value: GetIt.I<ProfileCubit>()),
          ],
          child: UiEffectHandler(
            effects: GetIt.I<UiEffectPort>(),
            child: TenturaResponsiveScope(child: child!),
          ),
        ),
      ),
    );
    await _settle(tester);
    if (path == kPathSettings) {
      expect(find.byType(SettingsScreen), findsOneWidget);
    } else {
      await _waitForHome();
    }
  }

  Future<void> _waitForHome() async {
    expect(find.byType(HomeScreen), findsOneWidget);
    final activation = GetIt.I<HomeActivationCubit>();
    // Drift runs on a background isolate. Let its responses reach the
    // test binding before a restart tears down the first widget tree.
    for (
      var attempt = 0;
      attempt < 100 && !activation.state.hydrated;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(activation.state.hydrated, isTrue);
    await _settle(tester);
  }

  Future<void> openSettings() async {
    final l10n = L10n.of(tester.element(find.byType(HomeScreen)))!;
    final navigationRail = find.byType(NavigationRail);
    final nav = navigationRail.evaluate().isNotEmpty
        ? navigationRail
        : find.byType(HomeBottomNavigationBar);
    final destination = profileDestination(tester, nav);
    await tester.ensureVisible(destination);
    await _tap(tester, destination.hitTestable());
    final settings = find.text(l10n.labelSettings);
    await revealProfileControl(tester, find.byType(ProfileScreen), settings);
    await _tap(tester, settings);
    expect(find.byType(SettingsScreen), findsOneWidget);
  }

  Future<void> rebuildHomeFromSettings() async {
    await openSettings();
    final router = _router!;
    await router.replaceAll([SettingsRoute()], updateExistingRoutes: false);
    await _settle(tester);
    expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);

    await router.replaceAll(
      [homeForTab(HomeTab.work)],
      updateExistingRoutes: false,
    );
    await _settle(tester);
    await _waitForHome();
  }

  Future<void> stop() async {
    if (!_initialized) return;
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    // Visited tabs can start work in simulated time while SQLite runs on a
    // real isolate. Let both queues progress during dependency disposal.
    var disposed = false;
    (Object, StackTrace)? error;
    await tester.runAsync(() async {
      unawaited(() async {
        try {
          await GetIt.I.reset();
        } on Object catch (exception, stack) {
          error = (exception, stack);
        } finally {
          disposed = true;
        }
      }());
    });
    for (var attempt = 0; attempt < 100 && !disposed; attempt++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(disposed, isTrue, reason: 'Signed-in fixture dependencies disposed');
    if (error case (final exception, final stack)) {
      Error.throwWithStackTrace(exception, stack);
    }
    SharedPreferences.resetStatic();
    _initialized = false;
    _router = null;
  }
}

class EmailPrivacyTestServer {
  EmailPrivacyTestServer(this.enabled);

  bool enabled;
  bool populated = false;
  bool explainerDismissed = false;
  int dismissalReads = 0;
  int dismissMutations = 0;
  bool rejectSeparateDismissal = false;
  bool? mutationAnswer;
  String? rawQueryResponse;
  int reads = 0;
  int profileFetches = 0;
  String profileDisplayName = 'Mira';
  final queryResponseBodies = <String>[];
  final writes = <bool>[];

  http.Response respond(http.Request request) {
    if (request.url.path.endsWith('/session/access-token')) {
      return _json({
        'subject': _accountId,
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final document = payload['query'] as String;
    if (document.contains(_query)) {
      return _respondToSetting(request.url.path, document, payload);
    }
    if (payload['operationName'] == 'UserFetchById') profileFetches++;
    final data = switch (payload['operationName']) {
      'UserFetchById' => {
        '__typename': 'query_root',
        'user_by_pk': {
          '__typename': 'user',
          'id': _accountId,
          'created_at': '2026-01-01T12:00:00Z',
          'display_name': profileDisplayName,
          'handle': 'mira',
          'description': '',
          'my_vote': 0,
          'trusts_viewer': false,
          'is_mutual_friend': false,
          'image': null,
          'scores': <Object>[],
          'user_presence': null,
          'user_availability': null,
        },
      },
      'MyContacts' => {
        'myContacts': [
          {
            'subjectId': _contactId,
            'contactName': 'A contact',
            'updatedAt': '2026-01-01T12:00:00Z',
          },
        ],
      },
      'NoisyWallEnabled' => {'noisyWallEnabled': false},
      'AttentionLiveObligations' => {'liveObligationBeacons': <String>[]},
      'FieldHiddenItems' => {'fieldHiddenItems': <Object>[]},
      'MyWorkInit' => {
        '__typename': 'query_root',
        'authoredNonArchived': [if (populated) _wireRequest()],
        'helpOfferedNonArchived': <Object>[],
        'obligationBeacons': <Object>[],
        'archivedIdHints': <Object>[],
      },
      'MyWorkArchived' => {
        'archivedRows': <Object>[],
        'helpOfferedArchived': <Object>[],
      },
      'InboxRoomContextBatch' => {'InboxRoomContextBatch': <Object>[]},
      'BeaconDisplayStatuses' => {'beaconDisplayStatuses': <Object>[]},
      'MyWorkAttention' => {'myWorkAttention': <Object>[]},
      'MyWorkLastActivityEvent' => {'myWorkLastActivityEvent': <Object>[]},
      'InboxFetch' => {'inbox_item': <Object>[]},
      'MyPosts' => {'myPosts': <Object>[]},
      _ => <String, Object?>{},
    };
    return _json({'data': data});
  }

  http.Response _respondToSetting(
    String path,
    String document,
    Map<String, dynamic> payload,
  ) {
    if (path != kPathGraphQLEndpointV2) {
      return _json({
        'errors': [
          {'message': 'Email discoverability belongs to the Tentura API'},
        ],
      });
    }

    final operation = parseString(document).definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == payload['operationName']);
    final fields = operation.selectionSet.selections
        .whereType<FieldNode>()
        .where(
          (field) => const {
            _query,
            _mutation,
            _dismissedQuery,
            _dismissMutation,
          }.contains(field.name.value),
        );
    final variables = payload['variables'] as Map<String, dynamic>?;
    final data = <String, Object?>{};
    for (final field in fields) {
      final responseKey = field.alias?.value ?? field.name.value;
      final name = field.name.value;
      if (operation.type == OperationType.query && name == _query) {
        reads++;
        final body =
            rawQueryResponse ??
            jsonEncode({
              'data': {responseKey: enabled},
            });
        final response = _jsonResponse(body);
        queryResponseBodies.add(response.body);
        if (fields.length == 1) return response;
        data[responseKey] = enabled;
      } else if (operation.type == OperationType.query &&
          name == _dismissedQuery) {
        dismissalReads++;
        data[responseKey] = explainerDismissed;
      } else if (operation.type == OperationType.mutation &&
          name == _dismissMutation) {
        dismissMutations++;
        if (rejectSeparateDismissal) {
          return _json({
            'errors': [
              {'message': 'Separate dismissal unavailable'},
            ],
          });
        }
        explainerDismissed = true;
        data[responseKey] = true;
      } else if (operation.type == OperationType.mutation &&
          name == _mutation) {
        final argument = field.arguments
            .singleWhere((arg) => arg.name.value == 'enabled')
            .value;
        final requested = switch (argument) {
          BooleanValueNode(:final value) => value,
          VariableNode(:final name) => variables?[name.value] as bool,
          _ => throw ArgumentError.value(
            argument,
            'enabled',
            'Expected a Boolean',
          ),
        };
        writes.add(requested);
        enabled = mutationAnswer ?? requested;
        // The real setting mutation saves the dismissal in the same write.
        if (enabled == requested) explainerDismissed = true;
        data[responseKey] = enabled;
      } else {
        throw StateError('Unexpected email discoverability operation');
      }
    }
    return _json({'data': data});
  }

  http.Response _json(Map<String, Object?> data) =>
      _jsonResponse(jsonEncode(data));

  http.Response _jsonResponse(String body) => http.Response(
    body,
    200,
    headers: {'content-type': 'application/json'},
  );
}

class _TestDirectories extends PathProviderPlatform {
  _TestDirectories(this.path);

  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationDocumentsPath() async => path;
}

const _wireRequestTitle = 'Fix the community garden fence';

Map<String, Object?> _aggregate(String type) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': 0},
};

Map<String, Object?> _wireRequest() => {
  '__typename': 'beacon',
  'id': 'b1',
  'title': _wireRequestTitle,
  'description': '',
  'needs': '',
  'tags': '',
  'status': 0,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'created_at': '2026-09-27T12:00:00Z',
  'updated_at': '2026-09-27T12:00:00Z',
  'status_changed_at': '2026-09-01T12:00:00Z',
  'beacon_images': [],
  'decision_admitted_helpers': <Object>[],
  'help_offers': [],
  'active_help_offers': [],
  'participant_help_offers': [],
  'admitted_helpers': [],
  'help_offers_aggregate': _aggregate('beacon_help_offer'),
  'unanswered_help_offers': _aggregate('beacon_help_offer'),
  'admitted_helpers_aggregate': _aggregate('beacon_admitted_helper'),
  'author': {
    '__typename': 'user',
    'id': _accountId,
    'display_name': 'Desk owner',
    'description': '',
    'scores': <Object>[],
  },
};
