import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'support/room_send_harness.dart';

void main() {
  for (final delivered in [true, false]) {
    testWidgets(
      'the composer shows upload progress until ${delivered ? 'delivery' : 'failure'}',
      (tester) async {
        await usePhoneSurface(tester);
        final gate = Completer<void>();
        final server = RecordingRoomSendRepository()
          ..createMessageGate = gate
          ..createMessageError = delivered
              ? null
              : const ConnectionUplinkException();
        final session = RoomSendHarness(server);
        await session.register();
        final room = session.newRoom();
        addTearDown(room.close);
        await session.mount(tester, room);
        expect(sendComposerProgress, findsNothing);
        await attachSendTestPhoto(tester);
        expect(find.byType(PendingAttachmentPreview), findsOneWidget);
        await enterRoomSend(tester, 'Photo of the site');
        await pumpUntilSendState(tester, () => server.requests.isNotEmpty);
        expect(server.requests.single.upload?.fileName, sendTestPhoto);
        // Keep the response gated while the composer has time to paint progress.
        await pumpUntilSendState(
          tester,
          () => sendComposerProgress.evaluate().isNotEmpty,
        );
        expect(server.finishedAttempts, 0);
        final showedProgress = sendComposerProgress.evaluate().isNotEmpty;

        if (!delivered) session.disconnect();
        gate.complete();
        await pumpSendFrames(tester);

        expect(sendComposerProgress, findsNothing);
        if (delivered) {
          expect(room.state.messages.single.id, server.committed.single.id);
          expect(sendComposerCancel, findsNothing);
        } else {
          expect(
            inSendComposer(find.text(sendTestCopy.beaconRoomSendFailedOffline)),
            findsOneWidget,
          );
          expect(
            inSendComposer(find.text(sendTestCopy.beaconRoomSendRetry)),
            findsOneWidget,
          );
        }
        expect(
          showedProgress,
          isTrue,
          reason: 'the pending upload belongs in the composer',
        );
      },
    );
  }
}
