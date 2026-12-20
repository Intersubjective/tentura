import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/a11y_focus.dart';
import 'beacon_detail_header_finders.dart';

Finder get overview => find.byType(BeaconNowSurface);
Finder get discussion => find.byType(BasicChatBody);
Finder get composer => find.byKey(TestIds.key(TestIds.roomMessageInput));
Finder get overviewTab => find.byKey(TestIds.key(TestIds.beaconTabNow));
Finder get discussionTab => find.byKey(TestIds.key(TestIds.beaconTabRoom));
Finder toolbarTitle(String text) =>
    inside(find.byType(TenturaTopBar), find.text(text));
String draftText(WidgetTester tester) =>
    tester.widget<TextField>(composer).controller!.text;

Finder _scroll(Finder surface) =>
    inside(surface, find.byType(Scrollable)).first;
ScrollPosition readingPosition(WidgetTester tester, Finder surface) =>
    tester.state<ScrollableState>(_scroll(surface)).position;

void expectOverviewStart(WidgetTester tester) {
  expect(overview, findsOneWidget);
  expect(inside(overview, requestDetailHeader), findsOneWidget);
  expect(readingPosition(tester, overview).pixels, closeTo(0, .5));
  final header = tester.getRect(requestDetailHeader);
  expect(
    header.top,
    greaterThanOrEqualTo(
      tester.getBottomLeft(find.byType(BeaconSurfaceTabs)).dy,
    ),
  );
  expect(header.bottom, lessThan(tester.getBottomLeft(overview).dy));
}

Finder messageTile(String id) => find.byWidgetPredicate(
  (w) => w is RoomMessageTile && w.message.id == id,
  description: 'Discussion message $id',
);

bool messageVisible(WidgetTester tester, String id) {
  final tile = messageTile(id);
  return tile.evaluate().length == 1 &&
      tester.getRect(_scroll(discussion)).contains(tester.getCenter(tile));
}

// A built tile can be outside the viewport (cache extent). Compare the same
// message in viewport coordinates, not just pixels from a changing list end.
typedef ReadingAnchor = ({String id, double dy});
ReadingAnchor visibleAnchor(WidgetTester tester) {
  final viewport = tester.getRect(_scroll(discussion));
  final candidates = <ReadingAnchor>[];
  for (final tile in tester.widgetList<RoomMessageTile>(
    inside(discussion, find.byType(RoomMessageTile)),
  )) {
    final id = tile.message.id;
    if (!messageVisible(tester, id)) continue;
    candidates.add((
      id: id,
      dy: tester.getTopLeft(messageTile(id)).dy - viewport.top,
    ));
  }
  expect(candidates, isNotEmpty);
  return candidates[candidates.length ~/ 2];
}

void expectReadingAnchor(WidgetTester tester, ReadingAnchor anchor) {
  expect(
    messageVisible(tester, anchor.id),
    isTrue,
    reason: 'Message ${anchor.id} must still be visible',
  );
  final y = tester.getTopLeft(messageTile(anchor.id)).dy;
  expect(y - tester.getTopLeft(_scroll(discussion)).dy, closeTo(anchor.dy, 1));
}

Future<void> settleReading(WidgetTester tester) async {
  // The room may display animated presence indicators indefinitely.
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<ReadingAnchor> readOlderMessages(WidgetTester tester) async {
  final scroll = _scroll(discussion);
  await tester.drag(scroll, const Offset(0, 620));
  await settleReading(tester);
  expect(readingPosition(tester, discussion).extentAfter, greaterThan(250));
  return visibleAnchor(tester);
}

Future<void> activateTitleWithKey(
  WidgetTester tester,
  Finder title,
  LogicalKeyboardKey key,
) async {
  final semantics = tester.ensureSemantics();
  try {
    await tester.pump();
    bool focused() => focusedSemanticsNodes().any(
      (node) => node.id == tester.getSemantics(title).id,
    );
    for (var i = 0; i < 40 && !focused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(
      focused(),
      isTrue,
      reason: 'Tab must reach the Request title',
    );
    await tester.sendKeyEvent(key);
    await settleReading(tester);
  } finally {
    semantics.dispose();
  }
}

/// The unread count badge on the Discussion tab showing [count].
Finder discussionUnreadBadge(int count) => find.descendant(
  of: discussionTab,
  matching: find.byWidgetPredicate(
    (w) => w is TenturaCountBadge && w.count == count,
    description: 'Discussion tab unread badge $count',
  ),
);
