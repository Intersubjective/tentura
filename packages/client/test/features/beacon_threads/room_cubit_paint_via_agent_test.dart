import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/burst_coalescer_test_timing.dart';
import 'room_cubit_fakes.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_message_provenance_wire.dart' show messageMetaText;
import 'support/wire_room_widget.dart';

const _peerId = 'Upeer00000001';
const _liveId = 'Mlive00000001';
const _liveBody = 'Буду в час.';

void main() {
  const cases = [
    (
      name:
          'a peer sees the assistant label on a new message without reloading',
      author: _peerId,
      wireMark: true,
    ),
    (
      name:
          'the author sees the assistant label on a new message sent for them',
      author: roomHintWireViewerId,
      wireMark: true,
    ),
    (
      name: 'a new message explicitly marked as human has no assistant label',
      author: _peerId,
      wireMark: false,
    ),
    (
      name:
          'a new message with no provenance in its payload has no assistant label',
      author: _peerId,
      wireMark: null,
    ),
  ];

  for (final scenario in cases) {
    testWidgets(scenario.name, (tester) async {
      const historyId = 'Mhistory00001';
      final server = RoomHintWireServer()
        ..messageRows = [
          roomHintWireMessageRow(
            id: historyId,
            authorId: _peerId,
            authorTitle: 'Анна',
            body: 'Встречаемся сегодня?',
            createdAt: '2026-12-15T11:00:00Z',
          ),
        ];
      // Mounts the real Discussion at 375×667 with Russian localization.
      final (:cubit, :wire) = await pumpWireRoom(tester, server);
      expect(cubit.state.myUserId, roomHintWireViewerId);
      expect(cubit.state.messages.map((message) => message.id), [historyId]);
      final messageReadsBefore = server.queried.where(_isMessageRead).length;
      expect(messageReadsBefore, greaterThan(0));

      // Only the socket knows about the new row. The viewer has not sent a
      // message locally, including when the assistant posts as the viewer.
      await tester.runAsync(() async {
        wire.socket.frames.add(
          jsonEncode({
            'type': 'subscription',
            'path': 'entity_changes',
            'payload': {
              'entity': 'room_message',
              'id': kRoomCubitFakeBeaconId,
              'event': 'insert',
              'actor_user_id': scenario.author,
              'message_id': _liveId,
              'message': {
                'id': _liveId,
                'beaconId': kRoomCubitFakeBeaconId,
                'authorId': scenario.author,
                'body': _liveBody,
                'createdAt': '2026-12-15T12:00:00Z',
                if (scenario.wireMark != null) 'viaAgent': scenario.wireMark,
              },
            },
          }),
        );
        // The socket batch and a wrongly queued snapshot refresh would
        // each have their own coalescing window.
        await pumpAfterHintBurst();
        await pumpAfterHintBurst();
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        server.queried.where(_isMessageRead),
        hasLength(messageReadsBefore),
        reason: 'insert paint must not require a separate message read',
      );
      final live = cubit.state.messages.where(
        (message) => message.id == _liveId,
      );
      expect(live, hasLength(1));
      expect(live.single.authorId, scenario.author);
      expect(live.single.body, _liveBody);

      final tile = find.byWidgetPredicate(
        (widget) => widget is RoomMessageTile && widget.message.id == _liveId,
      );
      expect(tile, findsOneWidget);
      final textBody = find.descendant(
        of: tile,
        matching: find.byType(RoomMessageTextBody),
      );
      expect(textBody, findsOneWidget);
      final label = find.descendant(
        of: textBody,
        matching: messageMetaText(L10nRu().beaconRoomMessageViaAssistant),
      );
      final viaAgent = scenario.wireMark == true;
      expect(
        (
          viaAgent: live.single.viaAgent,
          labelsInDateLine: label.evaluate().length,
        ),
        (viaAgent: viaAgent, labelsInDateLine: viaAgent ? 1 : 0),
      );
    });
  }
}

bool _isMessageRead(String query) =>
    query == 'RoomMessageList' || query == 'roomMessageTarget';
