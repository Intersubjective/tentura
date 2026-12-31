// The blocker pinned over a Request chat, from the `BeaconRoomStateGet`
// response through the real repository and RoomCubit to the chat body.

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';

import 'room_cubit_fakes.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/wire_room_widget.dart';

const _pinned = 'Blocked: Rain';

void main() {
  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets(
      'pinned blocker icon follows the painted text at text scale $scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final server = RoomHintWireServer()
          ..roomStateRow = {
            '__typename': 'v2_BeaconRoomStateRow',
            'beaconId': kRoomCubitFakeBeaconId,
            'currentLine': '',
            'currentLineRevision': 0,
            'openBlockerId': 'blocker-1',
            'openBlockerTitle': 'Rain',
            'lastRoomMeaningfulChange': null,
            'updatedAt': '2026-07-01T10:00:00.000Z',
            'updatedBy': null,
          };

        await pumpWireRoom(
          tester,
          server,
          locale: const Locale('en'),
          roomStateOverWire: true,
        );

        expect(server.queried, contains('BeaconRoomStateGet'));
        final text = find.text(_pinned);
        expect(text, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(text);
        final icon = tester.getRect(find.byIcon(BeaconHudRowIcons.now));
        final textRect = tester.getRect(text);
        if (scale == 2) {
          expect(paragraph.didExceedMaxLines, isTrue);
          expect(icon.top, moreOrLessEquals(textRect.top + 1, epsilon: 0.5));
        } else {
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(
            icon.center.dy,
            moreOrLessEquals(textRect.center.dy, epsilon: 0.5),
          );
        }
        expect(find.text('show more'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
