import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/bubble_touch.dart';
import 'support/room_body_harness.dart';

List<RoomMessage> _messages() => List.generate(
  60,
  (i) => RoomMessage(
    id: 'm$i',
    beaconId: 'b1',
    authorId: 'peer',
    author: const Profile(id: 'peer', displayName: 'Peer'),
    body: 'Message $i with enough text to make the bubble wide',
    createdAt: DateTime.utc(2026, 6, 30, 12).add(Duration(minutes: i)),
  ),
);

/// Opens a chat long enough to scroll and stops halfway through it.
Future<ScrollableState> _openChat(WidgetTester tester) async {
  await pumpBeaconRoomBody(
    tester,
    roomState: roomBodyState(messages: _messages()),
    enableComposer: false,
  );
  await pumpUntilViewportDone(tester);
  await tester.pumpAndSettle();
  final list = listScrollableState(tester);
  await scrollToMiddle(tester, list);
  return list;
}

Finder get _actionsSheet => find.text(
  lookupL10n(const Locale('en')).beaconRoomMessageActionsTitle,
);

Future<void> _dismissActions(WidgetTester tester) async {
  expect(_actionsSheet, findsOneWidget);
  tester.state<NavigatorState>(find.byType(Navigator)).pop();
  await tester.pumpAndSettle();
  expect(_actionsSheet, findsNothing);
}

void main() {
  testWidgets('dragging the chat by a bubble neither lifts it nor shows the '
      'hover toolbar', (tester) async {
    final list = await _openChat(tester);
    final bubble = bubbleOf(messageInMiddle(tester, list));
    final start = tester.getCenter(bubble);
    final before = list.position.pixels;
    void expectQuiet() {
      expect(bubbleScale(tester, bubble), 1.0);
      expectNoHoverToolbar();
    }

    final finger = await TimedPointer.create(tester);
    await finger.down(start);
    await tester.pump();
    expectQuiet();
    // A finger creeps through the touch slop before the chat follows it.
    var travelled = 0.0;
    for (final step in [...List.filled(10, 2.0), ...List.filled(5, 20.0)]) {
      await finger.moveBy(Offset(0, step));
      travelled += step;
      await tester.pump(const Duration(milliseconds: 16));
      expectQuiet();
    }
    expect((list.position.pixels - before).abs(), greaterThan(40));

    await finger.up();
    final mouse = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.hover(start + Offset(0, travelled));
    await pumpFrames(tester, const Duration(milliseconds: 1500), () {
      expectNoBubbleLifted(tester);
      expectNoHoverToolbar();
    });
    expect(_actionsSheet, findsNothing);
  });

  testWidgets('a finger that rests briefly and then drags the chat never '
      'lifts the bubble', (tester) async {
    final list = await _openChat(tester);
    final bubble = bubbleOf(messageInMiddle(tester, list));
    final before = list.position.pixels;
    void expectQuiet() {
      expect(bubbleScale(tester, bubble), 1.0);
      expectNoHoverToolbar();
    }

    final finger = await TimedPointer.create(tester);
    await finger.down(tester.getCenter(bubble));
    await pumpFrames(tester, const Duration(milliseconds: 150), expectQuiet);
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
      expectQuiet();
    }
    expect((list.position.pixels - before).abs(), greaterThanOrEqualTo(40));
    // Still down past the long-press time.
    await pumpFrames(tester, const Duration(milliseconds: 600), expectQuiet);
    await finger.up();
    await tester.pumpAndSettle();

    expectNoBubbleLifted(tester);
    expectNoHoverToolbar();
    expect(_actionsSheet, findsNothing);
  });

  testWidgets('a lifted bubble drops in the first frame of a drag and its '
      'actions stay closed', (tester) async {
    final list = await _openChat(tester);
    final bubble = bubbleOf(messageInMiddle(tester, list));
    final before = list.position.pixels;

    final finger = await TimedPointer.create(tester);
    await finger.down(tester.getCenter(bubble));
    await pumpFrames(tester, const Duration(milliseconds: 300), () {});
    expect(bubbleScale(tester, bubble), greaterThan(1.0));

    await finger.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(bubbleScale(tester, bubble), 1.0);
    await finger.moveBy(const Offset(0, 40));
    await pumpFrames(tester, const Duration(milliseconds: 600), () {
      expect(bubbleScale(tester, bubble), 1.0);
      expectNoHoverToolbar();
    });
    expect((list.position.pixels - before).abs(), greaterThan(20));
    await finger.up();
    await tester.pumpAndSettle();

    expectNoBubbleLifted(tester);
    expectNoHoverToolbar();
    expect(_actionsSheet, findsNothing);
  });

  testWidgets('a touch that stops a coasting chat lifts nothing, shows no '
      'toolbar and opens no actions', (tester) async {
    final list = await _openChat(tester);
    await flingChat(
      tester,
      list,
      tester.getCenter(bubbleOf(messageInMiddle(tester, list))),
    );
    void expectQuiet() {
      expectNoBubbleLifted(tester);
      expectNoHoverToolbar();
      expect(_actionsSheet, findsNothing);
    }

    final point = tester.getCenter(bubbleOf(messageInMiddle(tester, list)));
    final finger = await TimedPointer.create(tester);
    await finger.down(point);
    await tester.pump();
    expectQuiet();
    final stoppedAt = list.position.pixels;
    await pumpFrames(tester, const Duration(milliseconds: 700), expectQuiet);
    expect(list.position.pixels, stoppedAt, reason: 'the touch stopped it');

    await finger.up();
    final mouse = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.hover(point);
    await pumpFrames(tester, const Duration(milliseconds: 700), expectQuiet);
  });

  for (final held in const [
    Duration(milliseconds: 100),
    Duration(milliseconds: 300),
  ]) {
    testWidgets('a bubble held for ${held.inMilliseconds} ms stays flat while '
        'the chat scrolls by itself', (tester) async {
      final list = await _openChat(tester);
      final bubble = bubbleOf(messageInMiddle(tester, list));
      final position = list.position;
      final before = position.pixels;

      final finger = await TimedPointer.create(tester);
      await finger.down(tester.getCenter(bubble));
      await pumpFrames(tester, held, () {});
      if (held > const Duration(milliseconds: 200)) {
        expect(bubbleScale(tester, bubble), greaterThan(1.0));
      }

      unawaited(
        position.animateTo(
          before - 160,
          duration: const Duration(milliseconds: 600),
          curve: Curves.linear,
        ),
      );
      await tester.pump();
      expect(bubbleScale(tester, bubble), 1.0);
      var frames = 0;
      while (position.isScrollingNotifier.value && frames < 60) {
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
        if (position.isScrollingNotifier.value) {
          expect(bubbleScale(tester, bubble), 1.0);
        }
      }
      expect(position.pixels, closeTo(before - 160, 1));
      expect(frames, greaterThan(30));

      await finger.up();
      await tester.pumpAndSettle();
      expectNoBubbleLifted(tester);
    });
  }

  testWidgets('a long-pressed message leaves no hover toolbar once its actions '
      'are dismissed', (tester) async {
    final list = await _openChat(tester);
    final point = tester.getCenter(bubbleOf(messageInMiddle(tester, list)));

    final finger = await TimedPointer.create(tester);
    await finger.down(point);
    await pumpFrames(tester, const Duration(milliseconds: 560), () {});
    await finger.up();
    // Browsers follow a tap with a mouse hover at the same point.
    final mouse = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.hover(point);
    await pumpFrames(
      tester,
      kDoubleTapTimeout + const Duration(milliseconds: 50),
      expectNoHoverToolbar,
    );
    await tester.pumpAndSettle();
    await _dismissActions(tester);

    expectNoHoverToolbar();
    expectNoBubbleLifted(tester);
  });

  testWidgets('a drag, a stopped fling, a tap and a long press on different '
      'bubbles leave the chat at rest', (tester) async {
    final list = await _openChat(tester);
    final touched = <String>{};
    final mouse = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.mouse,
    );
    Offset nextBubble() {
      final id = messageInMiddle(tester, list, except: touched);
      touched.add(id);
      return tester.getCenter(bubbleOf(id));
    }

    void expectAtRest() {
      expectNoBubbleLifted(tester);
      expectNoHoverToolbar();
    }

    // Drag-scroll.
    var point = nextBubble();
    var finger = await TimedPointer.create(tester);
    await finger.down(point);
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await mouse.hover(point + const Offset(0, 80));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expectAtRest();
    expect(_actionsSheet, findsNothing);

    // Fling stopped by a touch.
    await scrollToMiddle(tester, list);
    await flingChat(tester, list, nextBubble());
    point = nextBubble();
    finger = await TimedPointer.create(tester);
    await finger.down(point);
    await tester.pump(const Duration(milliseconds: 100));
    await finger.up();
    await mouse.hover(point);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expectAtRest();
    expect(_actionsSheet, findsNothing);

    // A fresh tap opens actions without raising the bubble or toolbar.
    point = nextBubble();
    finger = await TimedPointer.create(tester);
    await finger.down(point);
    await tester.pump(const Duration(milliseconds: 50));
    await finger.up();
    await mouse.hover(point);
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expectAtRest();
    await _dismissActions(tester);
    expectAtRest();

    // Long press.
    point = nextBubble();
    finger = await TimedPointer.create(tester);
    await finger.down(point);
    await pumpFrames(tester, const Duration(milliseconds: 560), () {});
    await finger.up();
    await mouse.hover(point);
    await tester.pumpAndSettle();
    await _dismissActions(tester);
    expectAtRest();

    // The same chat still answers a mouse that really moves to a message.
    await tester.pump(const Duration(seconds: 1));
    await mouse.hover(nextBubble());
    await tester.pumpAndSettle();
    expectHoverToolbar();
  });
}
