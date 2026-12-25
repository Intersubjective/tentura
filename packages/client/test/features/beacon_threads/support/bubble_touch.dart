import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'chat_surface_finders.dart';

const _frame = Duration(milliseconds: 16);

/// A pointer whose events carry the test clock's time, as device events do, so
/// "right after the touch" and "a second later" differ in the events too.
class TimedPointer {
  TimedPointer._(this._tester, this._gesture);

  static Future<TimedPointer> create(
    WidgetTester tester, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async => TimedPointer._(tester, await tester.createGesture(kind: kind));

  final WidgetTester _tester;
  final TestGesture _gesture;
  bool _added = false;

  Duration get _now => Duration(
    microseconds: _tester.binding.clock.now().microsecondsSinceEpoch,
  );

  Future<void> down(Offset at) => _gesture.down(at, timeStamp: _now);

  Future<void> moveBy(Offset by, {Duration? timeStamp}) =>
      _gesture.moveBy(by, timeStamp: timeStamp ?? _now);

  Future<void> up({Duration? timeStamp}) =>
      _gesture.up(timeStamp: timeStamp ?? _now);

  /// Hovers (no button pressed) at [at]; the first call connects the device.
  Future<void> hover(Offset at) async {
    if (!_added) {
      _added = true;
      await _gesture.addPointer(location: at, timeStamp: _now);
      addTearDown(_gesture.removePointer);
    }
    await _gesture.moveTo(at, timeStamp: _now);
  }
}

/// Pumps [total] in display-sized frames, calling [onFrame] after each one.
Future<void> pumpFrames(
  WidgetTester tester,
  Duration total,
  VoidCallback onFrame,
) async {
  var left = total;
  while (left > Duration.zero) {
    final step = left < _frame ? left : _frame;
    await tester.pump(step);
    left -= step;
    onFrame();
  }
}

Finder get anyBubble =>
    find.byKey(TestIds.key(TestIds.roomMessageBubblePressScale));

Finder bubbleOf(String messageId) =>
    find.descendant(of: messageTile(messageId), matching: anyBubble);

double bubbleScale(WidgetTester tester, Finder bubble) =>
    tester.widget<Transform>(bubble).transform.getMaxScaleOnAxis();

void expectNoBubbleLifted(WidgetTester tester) {
  final bubbles = tester.widgetList<Transform>(anyBubble);
  expect(bubbles, isNotEmpty);
  expect(
    bubbles.map((bubble) => bubble.transform.getMaxScaleOnAxis()),
    everyElement(1.0),
    reason: 'no message is lifted',
  );
}

final _l10n = lookupL10n(const Locale('en'));

/// A message's overflow button, in its row or in its floating toolbar (which is
/// a child of the tile in the widget tree).
Finder get _messageOverflow => find.descendant(
  of: find.byType(RoomMessageTile),
  matching: find.byIcon(Icons.more_vert),
);

void expectNoHoverToolbar() {
  expect(_messageOverflow, findsNothing);
  expect(find.byTooltip(_l10n.beaconRoomActionReply), findsNothing);
  expect(find.byTooltip(_l10n.beaconRoomReactionAddTooltip), findsNothing);
}

/// The toolbar of a message that has all of actions, reply and reaction (as
/// every message in a room does).
void expectHoverToolbar() {
  expect(_messageOverflow, findsOneWidget);
  expect(find.byTooltip(_l10n.beaconRoomActionReply), findsOneWidget);
  expect(find.byTooltip(_l10n.beaconRoomReactionAddTooltip), findsOneWidget);
}

/// The message whose bubble is nearest the middle of [list], skipping [except].
String messageInMiddle(
  WidgetTester tester,
  ScrollableState list, {
  Set<String> except = const {},
}) {
  final viewport = list.context.findRenderObject()! as RenderBox;
  final middle = viewport.localToGlobal(viewport.size.center(Offset.zero)).dy;
  final distances = <String, double>{
    for (final tile in tester.widgetList<RoomMessageTile>(
      find.byType(RoomMessageTile),
    ))
      if (!except.contains(tile.message.id) &&
          bubbleOf(tile.message.id).evaluate().length == 1)
        tile.message.id:
            (tester.getCenter(bubbleOf(tile.message.id)).dy - middle).abs(),
  };
  expect(distances, isNotEmpty);
  return distances.entries.reduce((a, b) => a.value <= b.value ? a : b).key;
}

/// Puts [list] halfway, so it can scroll both ways.
Future<void> scrollToMiddle(WidgetTester tester, ScrollableState list) async {
  final position = list.position;
  expect(
    position.maxScrollExtent - position.minScrollExtent,
    greaterThan(600),
    reason: 'the chat is long enough to scroll',
  );
  position.jumpTo((position.minScrollExtent + position.maxScrollExtent) / 2);
  await tester.pump();
  await tester.pump(_frame);
}

/// Flicks the chat with a finger from [from] and returns while it still coasts.
///
/// The moves are stamped one display frame apart, as a device would: a debug
/// build in a browser can take long enough per frame that the test clock would
/// make the finger look stopped, and nothing would coast.
Future<void> flingChat(
  WidgetTester tester,
  ScrollableState list,
  Offset from,
) async {
  final finger = await TimedPointer.create(tester);
  var time = finger._now;
  await finger.down(from);
  for (var i = 0; i < 6; i++) {
    await tester.pump(_frame);
    time += _frame;
    await finger.moveBy(const Offset(0, 30), timeStamp: time);
  }
  await finger.up(timeStamp: time);
  await tester.pump(_frame);
  await tester.pump(_frame);
  final before = list.position.pixels;
  await tester.pump(_frame);
  expect(
    list.position.pixels,
    isNot(before),
    reason: 'the chat is still coasting',
  );
}
