import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import '../test/support/assistant_onboarding_copy.dart';
import 'invitee_journey_web_test.dart' show registerBrowserInvitee;
import 'support/e2e_test_helpers.dart';

const _phone = Size(375, 667);

const _reloadProbe = 'onboardingReloadProbe';
const _reloadResult = 'onboardingReloadResult';

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_reloadProbe)) {
    await _inspectReloadedHome();
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final language in ['en', 'ru']) {
    final ru = language == 'ru';
    testWidgets(
      'registration onboarding is readable and stays dismissed on a compact $language browser',
      (
        tester,
      ) async {
        await _launchWithOnboardingAvailable();
        tester.view.physicalSize = _phone * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await logout(tester);
        await GetIt.I<SettingsCubit>().setLocalePreference(language);
        final auth = GetIt.I<AuthCubit>();
        expect(auth.state.currentAccountId, isEmpty);
        // The app's own registration command, backed by the local API. A QA
        // cookie login would not exercise the client registration transition.
        unawaited(
          auth.signUp(
            displayName: 'Onboarding $language',
            invitationCode: '',
            discoverability: false,
          ),
        );
        await pumpUntil(
          tester,
          () => auth.state.currentAccountId.isNotEmpty,
          label: 'a real registration completes',
        );
        final account = auth.state.currentAccountId;
        await goToPath(tester, kPathHome);
        await pumpUntilVisible(tester, find.byType(HomeScreen));
        final home = tester.element(find.byType(HomeScreen));
        expect(MediaQuery.sizeOf(home), _phone);
        expect(Localizations.localeOf(home).languageCode, language);

        final title = _offerTitle(ru: ru);
        await pumpUntilVisible(
          tester,
          title,
          timeout: const Duration(seconds: 10),
          label: 'the onboarding banner on home',
        );
        final titleText = _renderedText(tester, title);
        await _expectReadable(tester, title);
        await _expectReadable(tester, _offerExplanation(ru: ru));
        final later = onboardingLater(ru: ru);
        await _expectReadable(tester, later);
        final close = onboardingClose(ru: ru).hitTestable();
        await tapAndSettle(tester, close.evaluate().isNotEmpty ? close : later);
        expect(title, findsNothing);
        await _reloadInSeparateDocument(tester, account, language, titleText);

        final seed = await auth.getSeedByAccountId(account);
        await logout(tester);
        expect(auth.state.currentAccountId, isEmpty);
        unawaited(auth.recoverAndSignIn(seed));
        await pumpUntil(
          tester,
          () => auth.state.currentAccountId == account,
          label: 'same member signs back in',
        );
        await goToPath(tester, kPathHome);
        await pumpUntilVisible(tester, find.byType(HomeScreen));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            title,
            findsNothing,
            reason: 'dismissed after sign-in ($language)',
          );
        }

        await goToPath(tester, kPathSettings);
        await pumpUntilVisible(tester, find.byType(SettingsScreen));
        final resume = onboardingResume(ru: ru);
        await _expectReadable(tester, resume);
        await tapAndSettle(tester, resume);
        final expectedPrompt = ru ? onboardingPromptRu : onboardingPromptEn;
        final prompt = find.text(expectedPrompt, findRichText: true);
        final l10n = lookupL10n(Locale(language));
        expect(
          assistantConnectionHelpUri,
          isNull,
          reason: 'the local web runner builds without a guide URL',
        );
        expect(find.text(l10n.assistantConnectionGuide), findsNothing);
        final unsupported = onboardingUnsupportedAssistant(ru: ru);
        await _expectReadable(tester, unsupported);
        final guidance = onboardingFallbackGuidance(ru: ru);
        expect(guidance, findsNothing);
        await tapAndSettle(tester, unsupported);
        await _expectReadable(tester, guidance);
        expect(find.text(l10n.assistantGrantVerified), findsNothing);
        expect(onboardingConnectionClaim(ru: ru), findsNothing);
        await _expectReadable(tester, prompt);
        await _expectReadable(tester, onboardingManualSetup(ru: ru));
        final copy = onboardingCopyPrompt(ru: ru);
        await _expectReadable(tester, copy);

        // Observe the browser-facing Flutter clipboard call without depending
        // on the headless browser's OS clipboard permission.
        final clipboard = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
        try {
          await tapAndSettle(tester, copy);
        } finally {
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        }
        expect(clipboard, [expectedPrompt]);
        expect(onboardingCopiedConfirmation(ru: ru), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final requestInvite in [false, true]) {
    testWidgets(
      requestInvite
          ? 'onboarding waits until the invited member leaves the Request for home'
          : 'the redeemed personal invite hands off to home before onboarding',
      (tester) async {
        await _launchWithOnboardingAvailable();
        tester.view.physicalSize = _phone * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        final request = await registerBrowserInvitee(
          tester,
          locale: 'en',
          requestInvite: requestInvite,
          requestTitle: 'Plan the neighbourhood repair day',
        );
        final offer = _offerTitle(ru: false);
        if (requestInvite) {
          expect(request, isNotNull);
          final detail = find.byType(BeaconViewScreen);
          await pumpUntilVisible(tester, detail);
          await pumpUntilVisible(tester, find.text(request!));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(offer, findsNothing, reason: 'Request first');
          }
          // Deliberately navigate to the home URL. The shell can be mounted
          // behind a Request, so its presence alone is not evidence of leaving.
          await goToPath(tester, kPathMyWork);
          expect(detail, findsNothing);
        } else {
          // Personal links are accepted during registration, on the landing.
          // They have no Request detail to visit after the handoff.
          expect(request, isNull);
          expect(find.byType(BeaconViewScreen), findsNothing);
        }
        await pumpUntilVisible(tester, find.byType(HomeScreen));
        await pumpUntilVisible(
          tester,
          offer,
          timeout: const Duration(seconds: 10),
          label: 'the onboarding banner on home after the invite',
        );
        await tapAndSettle(tester, onboardingLater());
        expect(offer, findsNothing);
      },
    );
  }
}

Future<void> _launchWithOnboardingAvailable() async {
  await launchApp(app.main);
  final settings = GetIt.I<SettingsRepositoryPort>();
  if (await settings.getAssistantConnectionHintDismissed()) {
    await settings.setAssistantConnectionHintDismissed(false);
    await launchApp(app.main);
  }
}

// Browser geometry operates on the rendered strings; the VM tests separately
// match the exact localized banner against both source catalogs.
Finder _offerTitle({required bool ru}) => ru
    ? find.textContaining(
        RegExp(
          r'^.{0,35}(?:сеть|людей|круг|связи).{0,30}тентур.{0,8}$',
          caseSensitive: false,
        ),
        findRichText: true,
      )
    : find.text(onboardingTitleEn, findRichText: true);

Finder _offerExplanation({required bool ru}) => find.textContaining(
  RegExp(
    ru
        ? r'^(?=.*(?:ассистент|помощник|ИИ))(?=.*(?:людей|приглас|приглаш|сеть|круг))[^.!?]+[.!?]$'
        : r'^(?=.*(?:assistant|AI))(?=.*(?:people|invit|network|group))[^.!?]+[.!?]$',
    caseSensitive: false,
  ),
  findRichText: true,
);

String _renderedText(WidgetTester tester, Finder text) {
  final rich = find.descendant(
    of: text,
    matching: find.byType(RichText),
    matchRoot: true,
  );
  return tester.renderObject<RenderParagraph>(rich).text.toPlainText();
}

// Reload a separate same-origin browser document; reloading the parent would
// terminate the Flutter integration test and give us no post-reload evidence.
Future<void> _reloadInSeparateDocument(
  WidgetTester tester,
  String account,
  String language,
  String title,
) async {
  final frame = web.HTMLIFrameElement()
    ..style.cssText =
        'position:fixed;left:0;top:0;width:375px;height:667px;border:0'
    ..src = Uri.base
        .replace(
          queryParameters: {
            _reloadProbe: jsonEncode([account, language, title]),
          },
          fragment: kPathHome,
        )
        .toString();
  web.document.body!.appendChild(frame);
  try {
    final child = frame.contentWindow!;
    String? report() =>
        child.getProperty<JSString?>(_reloadResult.toJS)?.toDart;
    await pumpUntil(
      tester,
      () => report() == 'ready',
      timeout: const Duration(seconds: 35),
      label: 'new browser document',
    );
    child.document.documentElement!.setAttribute(
      'data-onboarding-pre-reload',
      '',
    );
    child.location.reload();
    await pumpUntil(
      tester,
      () =>
          child.document.documentElement?.hasAttribute(
                'data-onboarding-pre-reload',
              ) ==
              false &&
          report() != null &&
          report() != 'ready',
      timeout: const Duration(seconds: 45),
      label: 'reloaded home result',
    );
    expect(report(), 'dismissed');
  } finally {
    frame.remove();
  }
}

Future<void> _inspectReloadedHome() async {
  void publish(String result) =>
      web.window.setProperty(_reloadResult.toJS, result.toJS);
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    publish('ready');
    return;
  }
  try {
    final data = jsonDecode(Uri.base.queryParameters[_reloadProbe]!) as List;
    final account = data[0] as String;
    final language = data[1] as String;
    final title = find.text(data[2] as String, findRichText: true);
    final home = find.byType(HomeScreen);
    await app.main();
    final live = LiveWidgetController(WidgetsBinding.instance);
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (home.evaluate().isEmpty ||
        GetIt.I<AuthCubit>().state.currentAccountId != account ||
        Localizations.localeOf(live.element(home)).languageCode != language) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          'The same account did not reach localized home after reload',
        );
      }
      await live.pump(const Duration(milliseconds: 100));
    }
    for (var i = 0; i < 20; i++) {
      if (title.evaluate().isNotEmpty) {
        throw StateError(
          'The dismissed onboarding banner returned after reload',
        );
      }
      await live.pump(const Duration(milliseconds: 100));
    }
    publish('dismissed');
  } catch (error) {
    publish('$error');
  }
}

/// Scroll each string into view, then check every laid-out line rather than
/// trusting the presence of a Text widget that might be ellipsized or clipped.
Future<void> _expectReadable(WidgetTester tester, Finder text) async {
  expect(text, findsOneWidget);
  await tester.ensureVisible(text);
  await tester.pump();
  final rich = find.descendant(
    of: text,
    matching: find.byType(RichText),
    matchRoot: true,
  );
  expect(rich, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(rich);
  final plainText = paragraph.text.toPlainText();
  expect(paragraph.didExceedMaxLines, isFalse, reason: plainText);
  final laidOut = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: plainText.length - 1,
      extentOffset: plainText.length,
    ),
  );
  expect(laidOut, isNotEmpty, reason: 'the end of "$plainText" is laid out');
  final lines = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: plainText.length,
    ),
  );
  // Text boxes must fit both the paragraph (no horizontal clipping) and the
  // compact viewport. Allow rounding differences in browser font metrics.
  final paragraphBounds = (Offset.zero & paragraph.size).inflate(1);
  final viewport = (Offset.zero & _phone).inflate(1);
  for (final box in lines) {
    final rect = box.toRect();
    expect(paragraphBounds.contains(rect.topLeft), isTrue, reason: plainText);
    expect(
      paragraphBounds.contains(rect.bottomRight),
      isTrue,
      reason: plainText,
    );
    expect(
      viewport.contains(paragraph.localToGlobal(rect.topLeft)),
      isTrue,
      reason: plainText,
    );
    expect(
      viewport.contains(paragraph.localToGlobal(rect.bottomRight)),
      isTrue,
      reason: plainText,
    );
  }
  expect(tester.takeException(), isNull);
}
