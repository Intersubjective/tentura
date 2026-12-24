// A long body as the server sends it (GraphQL -> repository -> RoomCubit ->
// chat) is folded, and opening it shows every line of that body.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';

import '../../support/typography_expectations.dart';
import 'support/folded_message_finders.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/wire_room_widget.dart';

void main() {
  // Real glyph widths: the test font is far wider than the app's.
  setUpAll(loadBundledBodyFont);

  testWidgets('a long message loaded from the server is folded to 8 lines and '
      'opens to the complete body', (tester) async {
    final body = numberedLines(30);
    final server = RoomHintWireServer()
      ..messageRows = [
        roomHintWireMessageRow(
          id: 'Rlong00000001',
          authorId: 'Uauthor000001',
          authorTitle: 'Анна',
          createdAt: '2026-06-30T12:00:00Z',
          body: body,
        ),
      ];
    await pumpWireRoom(tester, server);
    final tile = find.byType(RoomMessageTile);

    expect(visibleNumberedLines(tester, tile, 30), firstLines(8));

    final more = foldControl('Показать полностью');
    expect(more, findsOneWidget);
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tapAndSettle(tester, more);

    expectWholeBody(tile, body, first: numberedLine(1), last: numberedLine(30));
    final less = foldControl('Свернуть');
    expect(less, findsOneWidget);
    await tester.ensureVisible(less);
    await tester.pumpAndSettle();
    expect(visibleTextRect(tester, tile, numberedLine(30)), isNotNull);

    await tapAndSettle(tester, less);
    expect(visibleNumberedLines(tester, tile, 30), firstLines(8));
  });
}
