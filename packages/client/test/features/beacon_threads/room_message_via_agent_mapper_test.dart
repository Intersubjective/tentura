import 'package:flutter_test/flutter_test.dart';

import 'room_cubit_fakes.dart';
import 'support/room_message_provenance_wire.dart';

void main() {
  test(
    'the message history preserves assistant and manual provenance',
    () async {
      final link = RoomMessageProvenanceLink({
        'RoomMessageList': {
          'RoomMessageList': [assistantMessageRow(), manualMessageRow()],
        },
      });
      final messages = await provenanceRepository(link).fetchMessages(
        beaconId: kRoomCubitFakeBeaconId,
      );

      expect(messages.map((message) => message.id), [
        assistantMessageId,
        manualMessageId,
      ]);
      expect(messages.map(messageViaAgent), [true, false]);
    },
  );

  test(
    'a message looked up by ID requests and preserves assistant provenance',
    () async {
      final link = RoomMessageProvenanceLink({
        'RoomMessageTarget': {'roomMessageTarget': assistantMessageRow()},
      });
      final target = await provenanceRepository(link).fetchMessageTarget(
        beaconId: kRoomCubitFakeBeaconId,
        messageId: assistantMessageId,
      );

      expect(target?.id, assistantMessageId);
      expect(
        (
          selectsViaAgent: RoomMessageProvenanceLink.requestsViaAgent(
            link.requests.single,
            'roomMessageTarget',
          ),
          viaAgent: messageViaAgent(target!),
        ),
        (selectsViaAgent: true, viaAgent: true),
      );
    },
  );
}
