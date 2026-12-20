import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import '../test/features/beacon_threads/support/compact_composer.dart';
import '../test/features/beacon_view/request_reading_position_scenario.dart';
import '../test/features/beacon_view/request_tabs_scroll_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requestTabsScrollScenario();
  requestComposerPhoneScenario();
  requestBrowserKeyboardScenario();
  requestReadingPositionScenario();
}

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
  expect(inset(), 0);
  final room = await openPhotoDiscussion(tester, liveBrowserSize: size);
  final position = tester.state<ScrollableState>(roomViewport).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
  expectLatestMessageAboveComposer(tester, room);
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
      expect(
        tester.getBottomLeft(roomBar).dy,
        closeTo(size.height - inset(), 1),
      );
      expectLatestMessageAboveComposer(tester, room);
      expect(inputField(tester).controller!.text, '123');

      // Dismiss on the blank list gutter, not a message action or link.
      await touch(tester.getRect(roomViewport).centerLeft + const Offset(3, 0));
      await waitFor(
        'Keyboard closes and the browser viewport recovers',
        () =>
            !inputField(tester).focusNode!.hasFocus &&
            inset() == 0 &&
            (browser.height - fullHeight).abs() < 1,
      );
      expect(tester.getBottomLeft(roomBar).dy, closeTo(size.height, 1));
      expectLatestMessageAboveComposer(tester, room);
      expect(inputField(tester).controller!.text, '123');
    }
    if (size.width < 600) expect(emptyHeight, kMinInteractiveDimension);
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}
