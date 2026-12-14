import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';

import '../../support/phone_surface.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

void main() {
  testWidgets(
    'a confirmed message stays delivered when reconnect and a reopened room cannot refresh',
    (tester) async {
      await usePhoneSurface(tester);
      final server = RoomSendWire();
      await server.run(tester, (repo) async {
        final session = RoomSendHarness(repo);
        await session.register(userId: roomHintWireViewerId);
        await session.mountRoutes(tester);
        await openSendTestRoom(tester);
        const body = 'This message reached the server';
        await enterRoomSend(tester, body);
        await pumpSendFrames(tester);

        final write = server.writes.single;
        expect(write.variables['body'], body);
        final key = write.variables['clientMessageId'];
        expect(
          key,
          isA<String>().having((s) => s.isNotEmpty, 'nonempty', isTrue),
        );
        expect(server.committedIds, [sentOnWireId]);
        final delivered = find.byWidgetPredicate(
          (w) =>
              w is RoomMessageTile &&
              w.message.id == sentOnWireId &&
              w.message.body == body,
        );
        final retry = inSendComposer(
          find.text(sendTestCopy.beaconRoomSendRetry),
        );
        expect(delivered, findsOneWidget);
        expect(retry, findsNothing);

        server.failMessageReads = true;
        session.reconnect(userId: roomHintWireViewerId);
        await pumpSendFrames(tester);
        expect(server.failedMessageReads, greaterThan(0));
        expect(delivered, findsOneWidget);
        expect(retry, findsNothing);
        expect(server.writes, [write]);

        await popSendTestRoom(tester);
        expect(delivered, findsNothing);
        final failedBeforeReopen = server.failedMessageReads;
        await tester.tap(find.text(openSendTestRoomLabel).hitTestable());
        await pumpUntilSendState(
          tester,
          () => server.failedMessageReads > failedBeforeReopen,
        );
        await pumpSendFrames(tester);
        expect(server.failedMessageReads, greaterThan(failedBeforeReopen));
        expect(server.writes, [write]);
        expect(
          delivered,
          findsOneWidget,
          reason: 'a failed read cannot undo a write confirmed by the server',
        );
        expect(retry, findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );
}
