import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'support/room_send_harness.dart';

void main() {
  testWidgets('a delayed Enter send does not clear the next edit', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final server = RecordingRoomSendRepository()
      ..latency = const Duration(milliseconds: 1500);
    final session = RoomSendHarness(server);
    await session.register();
    final room = session.newRoom();
    addTearDown(room.close);
    await session.mount(tester, room);

    await enterRoomSend(tester, 'first');
    expect(server.requests.map((request) => request.body), ['first']);
    expect(server.committed, isEmpty);
    final canEditDuringSend = tester
        .widget<TextField>(sendComposerField)
        .enabled;
    await tester.enterText(sendComposerField, 'second');
    await tester.pump(const Duration(milliseconds: 1500));
    await pumpSendFrames(tester);

    expect(server.committed.single.body, 'first');
    expect(room.state.messages.single.body, 'first');
    expect(room.state.messages.single.id, server.committed.single.id);
    expect(sendComposerText(tester), 'second');
    expect(canEditDuringSend, isNot(false));
  });

  for (final delivered in [true, false]) {
    testWidgets(
      delivered
          ? 'reopening a room restores upload progress and delivers the message once'
          : 'reopening a room keeps a failed photo actionable with the original send key',
      (tester) async {
        await usePhoneSurface(tester);
        final reply = Completer<void>();
        final server = RecordingRoomSendRepository()..createMessageGate = reply;
        final session = RoomSendHarness(server);
        await session.register();
        await session.mountRoutes(tester);
        try {
          await openSendTestRoom(tester);
          await attachSendTestPhoto(tester);
          await pumpUntilSendState(
            tester,
            () => find.byType(PendingAttachmentPreview).evaluate().length == 1,
          );
          expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          const body = 'Photo before leaving';
          await enterRoomSend(tester, body);
          await pumpUntilSendState(tester, () => server.requests.isNotEmpty);
          final request = server.requests.single;
          expect(request.body, body);
          expect(request.upload?.fileName, sendTestPhoto);
          expect(request.key, isNotNull);

          await popSendTestRoom(tester);
          await openSendTestRoom(tester);
          expect(server.requests, [request]);
          expect(server.finishedAttempts, 0);
          final progressOnReopen = sendComposerProgress.evaluate().length;

          if (!delivered) {
            session.disconnect();
            server.createMessageError = const ConnectionUplinkException();
          }
          reply.complete();
          await pumpUntilSendState(tester, () => server.finishedAttempts == 1);
          expect(server.finishedAttempts, 1);

          final retry = inSendComposer(
            find.text(sendTestCopy.beaconRoomSendRetry),
          );
          if (!delivered) {
            final notice = inSendComposer(
              find.text(sendTestCopy.beaconRoomSendFailedOffline),
            );
            await pumpUntilSendState(
              tester,
              () => retry.hitTestable().evaluate().isNotEmpty,
            );
            expect(server.committed, isEmpty);
            expect(sendComposerProgress, findsNothing);
            expect(
              notice,
              findsOneWidget,
              reason: 'the reopened composer reports the failed upload',
            );
            expect(retry.hitTestable(), findsOneWidget);
            server.createMessageError = null;
            await tester.tap(retry.hitTestable());
            await pumpUntilSendState(
              tester,
              () => server.finishedAttempts == 2,
            );
            expect(server.requests, [request, request]);
            expect(server.finishedAttempts, 2);
          } else {
            expect(server.requests, [request]);
          }
          final saved = server.committed.single;
          final row = find.byWidgetPredicate(
            (w) => w is RoomMessageTile && w.message.body == body,
          );
          await pumpUntilSendState(tester, () => row.evaluate().length == 1);
          expect(row, findsOneWidget);
          expect(tester.widget<RoomMessageTile>(row).message.id, saved.id);
          expect(sendComposerProgress, findsNothing);
          expect(retry, findsNothing);
          expect(
            progressOnReopen,
            1,
            reason: 'the pending upload belongs to the reopened room',
          );
        } finally {
          if (!reply.isCompleted) reply.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
    );
  }
}
