import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../test/features/beacon_threads/support/room_send_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final delivered in [true, false]) {
    testWidgets(
      delivered
          ? 'a reopened chat finishes the same upload once'
          : 'a reopened chat offers Retry for the original failed upload',
      (tester) async {
        final upload = Completer<void>();
        final server = RecordingRoomSendRepository()
          ..createMessageGate = upload;
        final session = RoomSendHarness(server);
        await session.register();
        await session.mountRoutes(
          tester,
          roomId: delivered ? 'route-upload-success' : 'route-upload-retry',
        );

        try {
          await openSendTestRoom(tester);
          await attachSendTestPhoto(tester);
          final preview = find.byType(PendingAttachmentPreview);
          await pumpUntilSendState(
            tester,
            () => preview.evaluate().length == 1,
          );
          expect(preview, findsOneWidget);

          const body = 'Site photo';
          await tester.enterText(sendComposerField, body);
          final send = inSendComposer(
            find.byIcon(Icons.send_rounded),
          ).hitTestable();
          await pumpUntilSendState(tester, () => send.evaluate().length == 1);
          expect(send, findsOneWidget);
          await tester.tap(send);
          await pumpUntilSendState(tester, () => server.requests.isNotEmpty);
          final request = server.requests.single;
          expect(request.body, body);
          expect(request.upload?.fileName, sendTestPhoto);
          expect(request.key, isNotNull);
          // Idle animation timers are not readiness signals. Wait for the
          // pending indicator itself, and assert what was visible below.
          await pumpUntilSendState(
            tester,
            () => sendComposerProgress.evaluate().isNotEmpty,
          );
          final progressBeforePop = sendComposerProgress.evaluate().length;

          await popSendTestRoom(tester);
          await openSendTestRoom(tester);
          await pumpUntilSendState(
            tester,
            () => sendComposerProgress.evaluate().isNotEmpty,
          );
          final progressAfterReopen = sendComposerProgress.evaluate().length;
          expect(server.requests, [request]);
          expect(server.finishedAttempts, 0);
          expect(server.committed, isEmpty);

          // The response is released only after the old route was disposed and
          // the new route has finished entering. This is not a racing timer.
          if (!delivered) {
            session.disconnect();
            server.createMessageError = const ConnectionUplinkException();
          }
          upload.complete();
          await pumpUntilSendState(tester, () => server.finishedAttempts == 1);
          expect(
            server.finishedAttempts,
            1,
            reason: 'the gated upload finished',
          );

          final offline = inSendComposer(
            find.text(sendTestCopy.beaconRoomSendFailedOffline),
          );
          final retry = inSendComposer(
            find.text(sendTestCopy.beaconRoomSendRetry),
          );
          if (!delivered) {
            expect(server.committed, isEmpty);
            await pumpUntilSendState(
              tester,
              () => retry.hitTestable().evaluate().isNotEmpty,
            );
            expect(
              offline,
              findsOneWidget,
              reason: 'the new page shows Not sent for the completed failure',
            );
            expect(retry.hitTestable(), findsOneWidget);
            expect(sendComposerProgress, findsNothing);
            server.createMessageError = null;
            await tester.tap(retry.hitTestable());
            await pumpUntilSendState(
              tester,
              () => server.finishedAttempts == 2,
            );
            expect(server.finishedAttempts, 2);
            expect(server.requests, [request, request]);
          } else {
            expect(server.requests, [request]);
          }

          final saved = server.committed.single;
          expect(saved.body, body);
          final matchingTiles = find.byWidgetPredicate(
            (widget) =>
                widget is RoomMessageTile && widget.message.body == body,
          );
          await pumpUntilSendState(
            tester,
            () => matchingTiles.evaluate().length == 1,
          );
          expect(
            matchingTiles,
            findsOneWidget,
            reason: 'the new page displays the committed message exactly once',
          );
          expect(
            tester.widget<RoomMessageTile>(matchingTiles).message.id,
            saved.id,
          );
          expect(offline, findsNothing);
          expect(retry, findsNothing);
          expect(sendComposerProgress, findsNothing);
          expect(
            progressBeforePop,
            1,
            reason: 'the first page showed upload progress',
          );
          expect(
            progressAfterReopen,
            1,
            reason: 'the new page restored the same upload progress',
          );
        } finally {
          if (!upload.isCompleted) upload.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
