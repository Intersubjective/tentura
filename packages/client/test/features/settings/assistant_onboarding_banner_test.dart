@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/assistant_onboarding_catalog.dart';
import '../../support/assistant_onboarding_copy.dart';
import '../../support/localized_copy_source.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_shared_requests_wire.dart';
import '../../support/requests_filter_sheet.dart';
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
        await scrollToHomeOffer(tester, title);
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
    await scrollToHomeOffer(tester, onboardingTitleEn);
    expect(title, findsOneWidget);
    expect(await _deviceDismissed(tester), isFalse);
    await tapAccessControl(tester, onboardingLater());
    expect(title, findsNothing);
    expect(await _deviceDismissed(tester), isTrue);

    await app.stop();
    await app.start(path: kPathMyWork);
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
        final copy = localizedOnboardingTitle(
          _catalog('en'),
          _catalog(language),
        );
        final title = find.text(copy, findRichText: true);
        await scrollToHomeOffer(tester, copy);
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
    await scrollToHomeOffer(tester, onboardingTitleEn);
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
      await app.router.openHomeTab(HomeTab.work);
      await settleAccessScreen(tester);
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
    await app.router.openHomeTab(HomeTab.work);
    await settleAccessScreen(tester);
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

  group('Requests filter sheet of a new account', () {
    for (final phone in [smallRequestsPhone, kPhoneSurface]) {
      accessWidgetTest(
        'keeps all choices reachable and applies sort and scope at '
        '${phone.width.toInt()}×${phone.height.toInt()} in Russian',
        (tester, app) async {
          final requests = await _registerForRequests(tester, app, phone);
          expect(_visibleTitles(requests), ['Ящики', 'Арбузы']);

          await openRequestsFilterSheet(tester);
          final placement = requestsSheetPlacement(tester);
          for (final label in requestsFilterOptions) {
            await revealRequestsFilterOption(tester, label, phone);
          }

          await tapRequestsFilterControl(
            tester,
            await revealRequestsFilterOption(
              tester,
              alphabeticalRequestSort,
              phone,
            ),
          );
          expect(requestsFilterSheet, findsNothing);
          expect(requests.state.sort, MyWorkSort.alphabetical);
          expect(_visibleTitles(requests), ['Арбузы', 'Ящики']);

          await openRequestsFilterSheet(tester);
          await revealRequestsFilterOption(
            tester,
            alphabeticalRequestSort,
            phone,
          );
          _expectCheckedOption(tester, alphabeticalRequestSort);
          await tapRequestsFilterControl(
            tester,
            await revealRequestsFilterOption(tester, allRequestsScope, phone),
          );
          expect(requestsFilterSheet, findsNothing);
          expect(requests.state.filter, MyWorkFilter.all);
          expect(_visibleTitles(requests), [
            'Арбузы',
            'Ящики',
            'Черновой план',
          ]);

          await openRequestsFilterSheet(tester);
          await revealRequestsFilterOption(tester, allRequestsScope, phone);
          _expectCheckedOption(tester, allRequestsScope);
          expect(tester.takeException(), isNull);
          expect(
            placement.tappableDestinations,
            0,
            reason: 'No Home destination may take taps behind the sheet',
          );
          expect(
            placement.bottom,
            closeTo(phone.height, 0.01),
            reason: 'The sheet surface must reach the bottom of the screen',
          );
        },
      );
    }

    accessWidgetTest(
      'keeps All requests fully above the system inset and tappable on a small phone',
      (tester, app) async {
        const bottomInset = 34.0;
        tester.view
          ..padding = const FakeViewPadding(bottom: bottomInset)
          ..viewPadding = const FakeViewPadding(bottom: bottomInset);
        final requests = await _registerForRequests(
          tester,
          app,
          smallRequestsPhone,
        );
        expect(
          MediaQuery.viewPaddingOf(
            tester.element(find.byType(HomeScreen)),
          ).bottom,
          bottomInset,
        );
        await openRequestsFilterSheet(tester);
        final placement = requestsSheetPlacement(tester);
        final last = await revealRequestsFilterOption(
          tester,
          allRequestsScope,
          smallRequestsPhone,
          bottomInset: bottomInset,
        );
        await tapRequestsFilterControl(tester, last);
        expect(requestsFilterSheet, findsNothing);
        expect(requests.state.filter, MyWorkFilter.all);
        expect(placement.tappableDestinations, 0);
      },
    );
  });
}

Future<MyWorkCubit> _registerForRequests(
  WidgetTester tester,
  AccessApp app,
  Size phone,
) async {
  // accessWidgetTest has already installed the default 375×667 surface.
  if (phone != kPhoneSurface) {
    tester.view.physicalSize = phone;
    await tester.binding.setSurfaceSize(phone);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  app.server.authoredRequests = [
    _requestRow('Bboxes000001', 'Ящики', day: 3),
    _requestRow('Bfruit000001', 'Арбузы', day: 2),
    _requestRow(
      'Bdraft000001',
      'Черновой план',
      day: 1,
      status: BeaconStatus.draft,
    ),
  ];
  await _register(tester, app, locale: const Locale('ru'));
  final requests = tester
      .element(find.byType(MyWorkScreen))
      .read<MyWorkCubit>();
  for (
    var attempt = 0;
    attempt < 100 && !requests.state.firstLoadDone && !requests.state.hasError;
    attempt++
  ) {
    const step = Duration(milliseconds: 20);
    await tester.pump(step);
    await tester.runAsync(() => Future<void>.delayed(step));
  }
  await settleAccessScreen(tester);
  expect(requests.state.loadError, isNull);
  expect(requests.state.firstLoadDone, isTrue);
  expectRequestsHome(tester, phone, offered: false);
  return requests;
}

Map<String, Object?> _requestRow(
  String id,
  String title, {
  required int day,
  BeaconStatus status = BeaconStatus.open,
}) => {
  ...sharedRequestWireRow(id, title),
  'status': status.smallintValue,
  'created_at': '2026-10-0${day}T08:00:00Z',
  'updated_at': '2026-10-0${day}T08:00:00Z',
  'active_help_offers': <Object>[],
  'post_draft_attachments': <Object>[],
  'admitted_helpers': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': <Object>[],
};

Iterable<String> _visibleTitles(MyWorkCubit requests) =>
    requests.state.visibleCards.map((card) => card.beacon.title);

void _expectCheckedOption(WidgetTester tester, String label) {
  final checked = tester.semantics
      .simulatedAccessibilityTraversal()
      .map((node) => node.getSemanticsData())
      .where(
        (data) =>
            // A choice with a hint reads it after its name.
            data.label.split('\n').first == label &&
            data.flagsCollection.isInMutuallyExclusiveGroup,
      )
      .map((data) => data.flagsCollection.isChecked);
  expect(checked, [
    CheckedState.isTrue,
  ], reason: 'Reopening remembers "$label"');
}

Future<void> _register(
  WidgetTester tester,
  AccessApp app, {
  Locale locale = const Locale('en'),
}) async {
  app.server.signedIn = false;
  await app.start(path: kPathSignIn, locale: locale);
  await app.registerWithoutInvite();
  await app.router.openHomeTab(HomeTab.work);
  await settleAccessScreen(tester);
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
