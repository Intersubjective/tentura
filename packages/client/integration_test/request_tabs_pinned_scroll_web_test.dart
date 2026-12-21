import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/mark_thread_seen.req.gql.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/main.dart' as app;
import 'package:web/web.dart' as web;

import '../test/features/beacon_threads/support/compact_composer.dart';
import '../test/features/beacon_view/beacon_view_screen_harness.dart';
import '../test/features/beacon_view/request_discussion_wire.dart';
import '../test/features/beacon_view/request_reading_finders.dart';
import '../test/features/beacon_view/request_reading_position_scenario.dart';
import '../test/features/beacon_view/request_tabs_scroll_scenario.dart';
import '../test/support/phone_surface.dart';
import 'support/e2e_test_helpers.dart';

const _inspection = 'request-inspection';
const _snapshot = 'requestDiscussionLoaded';

Future<void> main() async {
  // Reload the app in a second document so the integration driver survives.
  if (Uri.base.queryParameters.containsKey(_inspection)) {
    await app.main();
    globalContext[_snapshot] =
        ((JSString title, JSString firstUnread, JSString newest) {
          return (toolbarTitle(title.toDart).evaluate().isNotEmpty &&
                  discussion.evaluate().isNotEmpty &&
                  (messageTile(firstUnread.toDart).evaluate().isNotEmpty ||
                      messageTile(newest.toDart).evaluate().isNotEmpty))
              .toJS;
        }).toJS;
    return;
  }
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // ChromeDriver sizes the outer window; the toolbar and minimum Chrome
  // width are not part of the Flutter viewport. Match the requested device.
  final phone = switch (web.window.outerHeight) {
    568 => const Size(320, 568),
    667 => kPhoneSurface,
    844 => const Size(390, 844),
    _ => null,
  };
  if (phone == null && web.window.innerWidth < 600) {
    fail(
      'Unsupported phone viewport: ${web.window.outerWidth}x${web.window.outerHeight}',
    );
  }
  if (phone != null) {
    testWidgets('browser exposes the requested logical phone dimensions', (
      tester,
    ) async {
      await _sizeChrome(binding, phone);
      final view = PlatformDispatcher.instance.implicitView!;
      await pumpUntil(
        tester,
        () => view.physicalSize / view.devicePixelRatio == phone,
        label: 'Flutter view at $phone',
      );
      debugPrint(
        'Request Chrome ${web.window.navigator.userAgent} view=$phone',
      );
    });
    requestPhoneSpaceScenario(phone);
    if (phone == kPhoneSurface) requestPhoneContentScenario();
    testWidgets(
      'switching from Discussion to Overview and back restores the same middle message',
      (tester) async {
        addTearDown(unregisterBeaconViewHarnessGetIt);
        await withPhotoDiscussion(
          tester,
          phone,
          const Locale('ru'),
          (_) => expectMiddleMessageRestored(tester),
        );
      },
    );
  }
  requestTabsScrollScenario();
  requestComposerPhoneScenario();
  requestBrowserKeyboardScenario();
  requestReadingPositionScenario();
  if (phone != null) {
    testWidgets(
      'Request links restore the unread boundary, open Overview and survive browser reload and Back',
      _requestLinks,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

Future<void> _sizeChrome(
  IntegrationTestWidgetsFlutterBinding binding,
  Size size,
) => binding
    .takeScreenshot('request-phone-viewport', {
      'width': size.width.round(),
      'height': size.height.round(),
    })
    .timeout(const Duration(seconds: 10));

/// The same trusted Chrome taps and keys run on desktop and Android. Only
/// Android Chrome has a software keyboard: run_request_keyboard_android.sh
/// requires both the browser and the engine to report its real geometry.
void requestBrowserKeyboardScenario() {
  testWidgets(
    'browser touches and typing keep the newest message and the draft visible across keyboard transitions',
    _browserKeyboard,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

Future<void> _browserKeyboard(WidgetTester tester) async {
  const requireIme = bool.fromEnvironment('REQUIRE_ANDROID_IME');
  final view = PlatformDispatcher.instance.implicitView!;
  final size = view.physicalSize / view.devicePixelRatio;
  if (requireIme) expect(size.width, lessThan(600));
  final browser = web.window.visualViewport!;
  final fullHeight = browser.height;
  double inset() => view.viewInsets.bottom / view.devicePixelRatio;
  double visibleBottom() =>
      view.physicalSize.height / view.devicePixelRatio - inset();
  // Android keeps the layout viewport and reports an inset. Desktop Chrome
  // resizes the Flutter view itself. Exercise both without faking MediaQuery.
  final reduced = Size(size.width, (size.height * .65).roundToDouble());
  if (!requireIme) {
    debugPrint(
      'Request Android soft keyboard: NOT RUN (REQUIRE_ANDROID_IME unset; desktop Chrome viewport resize only)',
    );
  }
  expect(inset(), 0);
  addTearDown(unregisterBeaconViewHarnessGetIt);
  await withPhotoDiscussion(tester, size, const Locale('ru'), (wire) async {
    await tester.binding.setSurfaceSize(null);
    await settleReading(tester);
    expectWholeMessage(tester, wire.newest);
    expect(inputField(tester).controller!.text, isEmpty);
    final emptyHeight = tester.getSize(roomInput).height;

    Future<void> waitFor(String event, bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready(), isTrue, reason: event);
      await tester.pumpAndSettle();
    }

    // The integration_test screenshot handshake dispatches trusted input
    // through the existing WebDriver session. No image is compared.
    final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
    Future<void> touch(Offset point) async {
      final bounds = web.document
          .querySelector('flutter-view')!
          .getBoundingClientRect();
      await binding
          .takeScreenshot('touch-sheet-control', {
            'x': (bounds.left + point.dx).round(),
            'y': (bounds.top + point.dy).round(),
          })
          .timeout(const Duration(seconds: 10));
      await tester.pump();
    }

    var restoreChrome = false;
    final previous = binding.shouldPropagateDevicePointerEvents;
    binding.shouldPropagateDevicePointerEvents = true;
    try {
      for (var cycle = 0; cycle < 2; cycle++) {
        expect(roomInput.hitTestable(), findsOneWidget);
        await touch(tester.getCenter(roomInput));
        await waitFor(
          'Chrome focuses the input and opens the keyboard (cycle $cycle)',
          () =>
              inputField(tester).focusNode!.hasFocus &&
              (!requireIme || (inset() > 0 && browser.height < fullHeight)),
        );
        if (!requireIme) {
          restoreChrome = true;
          await _sizeChrome(binding, reduced);
          await waitFor(
            'Chrome and Flutter shrink around the focused editor',
            () =>
                (browser.height - reduced.height).abs() <= 1 &&
                (visibleBottom() - reduced.height).abs() <= 1,
          );
        }
        expect(browser.height, lessThan(fullHeight));
        expect(inputField(tester).focusNode!.hasFocus, isTrue);
        if (cycle == 0) {
          await binding
              .takeScreenshot('type-discussion-draft')
              .timeout(const Duration(seconds: 10));
          await waitFor(
            'Chrome enters the draft',
            () => inputField(tester).controller!.text == '123',
          );
        }
        if (requireIme) {
          expect(inset(), greaterThan(0));
          expect(inset(), closeTo(fullHeight - browser.height, 2));
        }
        final bottom = tester.getBottomLeft(roomBar).dy;
        expect(bottom, closeTo(visibleBottom(), 1));
        expect(bottom, closeTo(browser.height, 1));
        expect(bottom, lessThan(fullHeight));
        debugPrint(
          'Request keyboard cycle=$cycle androidIme=$requireIme full=$fullHeight visual=${browser.height} inset=${inset()} composer=$bottom',
        );
        expectWholeMessage(tester, wire.newest);
        expect(inputField(tester).controller!.text, '123');

        // Dismiss on the blank list gutter, not a message action or link.
        await touch(
          tester.getRect(roomViewport).centerLeft + const Offset(3, 0),
        );
        if (!requireIme) {
          await _sizeChrome(binding, size);
          restoreChrome = false;
        }
        await waitFor(
          'Keyboard closes and the browser viewport recovers',
          () =>
              !inputField(tester).focusNode!.hasFocus &&
              inset() == 0 &&
              (visibleBottom() - size.height).abs() <= 1 &&
              (browser.height - fullHeight).abs() < 1,
        );
        expect(tester.getBottomLeft(roomBar).dy, closeTo(size.height, 1));
        expectWholeMessage(tester, wire.newest);
        expect(inputField(tester).controller!.text, '123');
      }
      if (size.width < 600) expect(emptyHeight, kMinInteractiveDimension);
    } finally {
      binding.shouldPropagateDevicePointerEvents = previous;
      if (restoreChrome) await _sizeChrome(binding, size);
    }
    await tester.tap(overviewTab);
    await settleReading(tester);
    expect(overview, findsOneWidget);
    final reads = wire.requestsFor('RoomMessageList').length;
    wire.postWhileHidden();
    await settleReading(tester);
    await tester.tap(discussionTab);
    await waitFor(
      'hidden arrival is rendered from a fresh wire snapshot',
      () => messageVisible(tester, wire.newest),
    );
    expect(wire.requestsFor('RoomMessageList').length, greaterThan(reads));
    expectWholeMessage(tester, wire.newest);
    expect(inputField(tester).controller!.text, '123');
  });
}

Future<void> _requestLinks(WidgetTester tester) async {
  await launchApp(app.main);
  await pumpSettleBounded(tester);
  final fixture = await bootstrapClosureFixture(
    runId: uniqueRunId('phone-reading'),
  );
  final id = fixture.beaconId;
  final helper = fixture.helperEmails.first;
  final admission = await postGraphQlAsUser(
    email: fixture.authorEmail,
    restoreEmail: fixture.authorEmail,
    request: GAcceptHelpOfferReq(
      (b) => b.vars
        ..beaconId = id
        ..offerUserId = fixture.helperUserIds.first,
    ),
  );
  expect((admission['data'] as Map)['acceptHelpOffer'], isNotNull);
  await logout(tester);
  await loginAs(tester, helper);
  final chat = GetIt.I<BeaconThreadsCase>();
  final ids = <String>[];
  for (var i = 0; i < 24; i++) {
    final posted = await chat.createMessage(
      beaconId: id,
      body: 'Packing list $i: books and shelves',
    );
    ids.add(posted!);
    if (i == 5) {
      final boundary = (await chat.fetchMessages(
        beaconId: id,
      )).singleWhere((m) => m.id == posted);
      final seen = await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: helper,
        request: GMarkThreadSeenReq(
          (b) => b.vars
            ..beaconId = id
            ..threadId = RequestThread.generalId
            ..readThroughAt = boundary.createdAt.toUtc().toIso8601String(),
        ),
      );
      expect((seen['data'] as Map)['MarkThreadSeen'], isNotNull);
    }
  }
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  expect(
    (await GetIt.I<BeaconThreadsCase>().listThreads(
      id,
    )).singleWhere((t) => t.isGeneral).unreadCount,
    18,
  );
  final path = '$kPathBeaconView/$id';
  await goToDeepLink(
    tester,
    '$path?tab=$kBeaconViewTabThreads&thread=${RequestThread.generalId}',
  );
  await pumpUntilVisible(tester, composer);
  await pumpUntil(
    tester,
    () => messageVisible(tester, ids[6]),
    label: 'first unread message',
  );
  await settleReading(tester);
  expect(messageVisible(tester, ids[6]), isTrue);
  expect(messageVisible(tester, ids.last), isFalse);
  debugPrint(
    'Request unread anchor=${ids[6]} rect=${tester.getRect(messageTile(ids[6]))}',
  );
  await goToDeepLink(tester, '$path?tab=now');
  await pumpUntilVisible(tester, overview);
  expectOverviewStart(tester);
  expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');

  // Use two real document navigations. The Request title proves the data
  // reloaded; a rendered Discussion message distinguishes Chat from Overview.
  Uri document(String name, String route) => Uri.parse(
    web.window.location.href,
  ).replace(queryParameters: {_inspection: name}, fragment: route);
  final previous = document('previous', kPathMyWork);
  final popup = web.window.open(previous.toString(), '_blank');
  if (popup == null) fail('Chrome could not open the Request inspection tab');
  // JS interop members cannot be torn off; name the call instead.
  void closeInspection() => popup.close();
  addTearDown(closeInspection);
  JSFunction? snapshot() => popup.getProperty<JSFunction?>(_snapshot.toJS);
  await pumpUntil(
    tester,
    () => snapshot() != null && popup.location.hash == '#$kPathMyWork',
    label: 'previous route to render',
  );
  final previousUrl = popup.location.href;
  popup.location.assign(
    document('detail', '$path?tab=$kBeaconViewTabThreads').toString(),
  );
  bool loaded() {
    if (!popup.location.hash.startsWith('#$path')) return false;
    final result =
        snapshot()?.callAsFunction(
              null,
              fixture.beaconTitle.toJS,
              ids[6].toJS,
              ids.last.toJS,
            )
            as JSBoolean?;
    return result?.toDart ?? false;
  }

  await pumpUntil(
    tester,
    loaded,
    label: 'Request Discussion to render before reload',
  );
  final original = popup.location.hash;
  expect(
    Uri.parse(original.substring(1)).queryParameters['tab'],
    kBeaconViewTabThreads,
  );
  const marker = 'data-before-request-reload';
  popup.document.documentElement!.setAttribute(marker, '');
  popup.location.reload();
  await pumpUntil(
    tester,
    () =>
        popup.document.documentElement?.hasAttribute(marker) == false &&
        loaded(),
    label: 'same Request and Discussion in a new document',
  );
  expect(popup.location.hash, original);
  debugPrint('Request reload $original');
  popup.history.back();
  await pumpUntil(
    tester,
    () => popup.location.href == previousUrl,
    label: 'Back to previous route',
  );
  expect(popup.location.hash, '#$kPathMyWork');
  debugPrint('Request Back ${popup.location.hash}');
}
