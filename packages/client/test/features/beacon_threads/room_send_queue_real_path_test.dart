import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

void main() {
  testWidgets(
    're-sending a photo after cancelling its lost acknowledgement shows one message',
    (tester) async {
      await usePhoneSurface(tester);
      final response = Completer<void>();
      final server = RoomSendWire()..afterUploadCommit = response;
      await server.run(tester, (repo) async {
        final session = RoomSendHarness(repo);
        await session.register(userId: roomHintWireViewerId);
        final room = session.newRoom();
        try {
          await session.mount(tester, room);
          await attachSendTestPhoto(tester);
          expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          const body = 'Карта встречи';
          await enterRoomSend(tester, body);
          await pumpUntilSendState(
            tester,
            () => server.committedIds.isNotEmpty,
          );
          expect(server.uploadedFiles, [sendTestPhoto]);
          expect(server.committedIds, [sentOnWireId]);
          final key = server.writes.single.variables['clientMessageId'];
          expect(
            key,
            isA<String>().having((s) => s.isNotEmpty, 'nonempty', isTrue),
          );
          expect(room.state.messages.single.id, 'local:$key');
          expect(sendComposerCancel, findsOneWidget);

          await tester.tap(sendComposerCancel);
          await pumpUntilSendState(
            tester,
            () => sendComposerText(tester) == body,
          );
          // Text is restored post-frame; paint the attachment preview too.
          await tester.pump();
          expect(server.abortedResponses, [sentOnWireId]);
          expect(sendComposerText(tester), body);
          expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          expect(server.writes, hasLength(1));
          server.afterUploadCommit = null;
          response.complete();

          final send = inSendComposer(
            find.byTooltip(sendTestCopy.tooltipSendMessage),
          );
          await tester.tap(send);
          await pumpUntilSendState(
            tester,
            () =>
                server.writes.length == 2 &&
                !room.state.outbox!.uploading &&
                room.state.messages.any(
                  (message) => message.id == sentOnWireId,
                ),
          );
          await pumpSendFrames(tester);
          expect(server.uploadedFiles, [sendTestPhoto, sendTestPhoto]);
          expect(
            {
              'wire calls': server.writes
                  .map(
                    (write) => (
                      write.variables['clientMessageId'],
                      write.variables['body'],
                    ),
                  )
                  .toList(),
              'committed server IDs': server.committedIds,
              'matching room rows': room.state.messages
                  .where((message) => message.body == body)
                  .map((message) => message.id)
                  .toList(),
            },
            {
              'wire calls': [(key, body), (key, body)],
              'committed server IDs': [sentOnWireId],
              'matching room rows': [sentOnWireId],
            },
          );
          expect(
            find.byWidgetPredicate(
              (w) => w is RoomMessageTile && w.message.body == body,
            ),
            findsOneWidget,
          );
          expect(sendComposerText(tester), isEmpty);
        } finally {
          if (!response.isCompleted) response.complete();
          await pumpSendFrames(tester);
          await tester.pumpWidget(const SizedBox.shrink());
          await room.close();
        }
      });
    },
  );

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
