import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import 'support/post_collage_fixture.dart';

void main() {
  testWidgets('a photo reply shows both square previews and opens the second', (
    tester,
  ) async {
    await pumpCollageReply(tester, collageAttachments(2));

    final bubble = find.byType(RoomMessageTile);
    expect(
      find.descendant(of: bubble, matching: find.byType(PageView)),
      findsNothing,
    );
    for (final icon in [Icons.chevron_left, Icons.chevron_right]) {
      expect(
        find.descendant(of: bubble, matching: find.byIcon(icon)),
        findsNothing,
      );
    }
    expect(
      find.descendant(of: bubble, matching: find.text('1/2')),
      findsNothing,
    );
    final collage = photoCollageIn(bubble);
    expect(collage, findsOneWidget);
    final tiles = photoCollageTiles(collage);
    expect(tiles, findsNWidgets(2));
    final first = tester.getRect(tiles.first);
    final second = tester.getRect(tiles.last);
    expect(first.width, closeTo(first.height, 1));
    expect(second.width, closeTo(second.height, 1));
    expect(second.left, greaterThan(first.right));
    expect(second.top, closeTo(first.top, 1));

    await tester.tap(tiles.last);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TenturaFullscreenImageViewer>(
            find.byType(TenturaFullscreenImageViewer),
          )
          .initialIndex,
      1,
    );
    expect(find.text('2 / 2'), findsOneWidget);
  });
}
