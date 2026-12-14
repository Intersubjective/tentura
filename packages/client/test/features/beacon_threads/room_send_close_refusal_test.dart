import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

void main() {
  testWidgets(
    'a server refusal after closing a discussion keeps the text and photo with feedback below the field',
    (tester) async {
      await usePhoneSurface(tester);
      final upload = Completer<void>();
      final server = RoomSendWire()..beforeUploadCommit = upload;
      await server.run(tester, (repo) async {
        final session = RoomSendHarness(repo);
        await session.register(userId: roomHintWireViewerId);
        final room = session.newRoom();
        try {
          await session.mount(tester, room);
          await attachSendTestPhoto(tester);
          final preview = find.byType(PendingAttachmentPreview);
          expect(preview, findsOneWidget);
          const body = 'Photo from the meeting';
          await enterRoomSend(tester, body);
          await pumpSendFrames(tester);
          expect(server.writes.single.variables['body'], body);
          expect(server.uploadedFiles, [sendTestPhoto]);

          // The room looked open on submit. The server closes it before accepting the upload.
          server.refuseClosedRoom = true;
          upload.complete();
          await pumpSendFrames(tester);
          expect(server.committedIds, isEmpty);
          expect(room.state.messages, isEmpty);
          expect(sendComposerText(tester), body);
          expect(
            tester.widget<PendingAttachmentPreview>(preview).upload.fileName,
            sendTestPhoto,
          );
          expect(
            inSendComposer(find.text(sendTestCopy.beaconRoomSendFailedOffline)),
            findsNothing,
          );

          final inline = inSendComposer(
            find.textContaining(sendTestCopy.beaconRoomMessageReadOnlyHint),
          );
          expect(
            inline,
            findsOneWidget,
            reason:
                'the refusal must be localized in the composer, not just a snackbar',
          );
          expect(
            tester.getTopLeft(inline).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(sendComposerField).dy),
          );
        } finally {
          await room.close();
        }
      });
    },
  );
}
