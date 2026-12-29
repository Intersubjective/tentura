import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/room_send_outbox.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'room_cubit_fakes.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

class _TrailingUploadGate extends RecordingRoomSendRepository {
  final finishUpload = Completer<void>();
  final trailingUploads = <({String messageId, String fileName})>[];

  @override
  Future<void> addMessageAttachment({
    required String beaconId,
    required String messageId,
    required RoomPendingUpload upload,
  }) async {
    trailingUploads.add((messageId: messageId, fileName: upload.fileName));
    await finishUpload.future;
  }
}

void main() {
  group('Room outbox failure recovery', () {
    test(
      'an applied read-only restore leaves the offline send first for Retry',
      () async {
        final server = RecordingRoomSendRepository()
          ..createMessageError = readOnlyRoomSendError;
        final session = RoomSendHarness(server);
        await session.register();
        final room = session.newRoom();
        addTearDown(room.close);
        await awaitRoomCubitLoad(room);

        expect(await room.enqueueMessage('Read-only draft', [], []), isFalse);
        final first = server.requests.single;
        final restore = room.state.outbox!.restore;
        expect(restore?.key, first.key);
        expect(restore?.submittedBody, first.body);
        room.acknowledgeSendRestore(first.key!);
        expect(room.state.outbox!.restore, isNull);

        server.createMessageError = const ConnectionUplinkException();
        session.disconnect();
        expect(await room.enqueueMessage('Offline draft', [], []), isFalse);
        final second = server.requests.last;
        expect(second.key, isNot(first.key));
        final failures = room.state.outbox!.failures;
        expect(failures.first.send.key, second.key);
        expect(failures.first.reason, RoomSendFailure.transport);
        expect(room.state.sendFailedOffline, isTrue);
      },
    );

    test(
      're-sending a cancelled draft reuses the upload key only if the content is unchanged',
      () async {
        final server = RecordingRoomSendRepository();
        late RecordingRoomSendCase sends;
        final session = RoomSendHarness(
          server,
          buildCase: (realtime) =>
              sends = RecordingRoomSendCase(server, realtime),
        );
        await session.register();
        final room = session.newRoom();
        addTearDown(room.close);
        await awaitRoomCubitLoad(room);

        // Exercise the edited case first so it is checked even when reuse is broken.
        for (final (originalBody, editedBody) in [
          ('First map', 'Updated map'),
          ('Second map', null),
        ]) {
          final upload = roomCubitFakeUpload('map.png');
          final response = Completer<void>();
          server.afterMessageCommit = response;
          final result = room.enqueueMessage(originalBody, [upload], [])!;
          final original = sends.attempts.last;
          final key = original.key!;
          try {
            expect(server.committed.last.body, originalBody);
            expect(original.isRetry, isFalse);
            expect(
              room.state.messages
                  .where((message) => message.id.startsWith('local:'))
                  .map((message) => message.id),
              ['local:$key'],
            );
            expect(room.state.outbox!.cancelKey, key);
            room.cancelUpload(key);
          } finally {
            server.afterMessageCommit = null;
            // The server received and committed the upload, but Cancel closed
            // the transport before the client could confirm the response.
            response.completeError(const ConnectionUplinkException());
            await result;
          }
          expect(await result, isFalse);
          final restored = room.state.outbox!.restore!;
          expect(restored.key, key);
          expect(restored.submittedBody, originalBody);
          expect(restored.uploads, [upload]);
          room.acknowledgeSendRestore(restored.key);

          final resubmissionBody = editedBody ?? restored.submittedBody;
          final attemptsBefore = sends.attempts.length;
          final resubmission = room.enqueueMessage(
            resubmissionBody,
            restored.uploads,
            [],
          )!;
          final next = sends.attempts.last;
          final localIds = room.state.messages
              .where((message) => message.id.startsWith('local:'))
              .map((message) => message.id)
              .toList();
          expect(await resubmission, isTrue);
          expect(sends.attempts, hasLength(attemptsBefore + 1));
          expect(next.body, resubmissionBody);
          expect(next.isRetry, editedBody == null);
          expect(next.key, editedBody == null ? key : isNot(key));
          expect(localIds, ['local:${editedBody == null ? key : next.key}']);
        }
      },
    );
  });

  testWidgets(
    'rapid Enter submissions deliver forty distinct messages serially in order',
    (tester) async {
      await usePhoneSurface(tester);
      const latency = Duration(milliseconds: 1500);
      final server = RecordingRoomSendRepository()..latency = latency;
      final session = RoomSendHarness(server);
      await session.register();
      final room = session.newRoom();
      addTearDown(room.close);
      await session.mount(tester, room);
      final bodies = [for (var index = 1; index <= 40; index++) 'm$index'];

      // No fake time passes between Enter presses. A later attempt must wait
      // behind the earlier one, not be dropped or sent in parallel.
      for (final body in bodies) {
        await enterRoomSend(tester, body);
      }
      final startedBeforeAnyResponse = server.requests
          .map((r) => r.body)
          .toList();

      // WidgetTester uses fake time. This loop has a fixed limit even if the
      // queue never empties; it does not wait on any of the send futures.
      for (var index = 0; index < bodies.length + 1; index++) {
        await tester.pump(latency);
      }
      await pumpSendFrames(tester);

      expect(startedBeforeAnyResponse, ['m1']);
      expect(server.requests.map((request) => request.body), bodies);
      expect(server.startedWhileAnotherWasPending, isEmpty);
      expect(server.requests.map((r) => r.key), everyElement(isNotNull));
      expect(
        server.requests.map((r) => r.key).toSet(),
        hasLength(bodies.length),
      );
      expect(server.committed.map((message) => message.body), bodies);
      final ownRows = room.state.messages.where(
        (m) => m.authorId == kRoomCubitFakeMyUserId,
      );
      expect(ownRows.map((m) => m.body), bodies);
      expect(ownRows.map((m) => m.id), server.committed.map((m) => m.id));
    },
  );

  testWidgets(
    'Cancel removes an uploading send and restores the text and photo',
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
          expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          await enterRoomSend(tester, 'A map for tomorrow');
          await pumpSendFrames(tester);
          expect(server.uploadedFiles, [sendTestPhoto]);
          expect(server.committedIds, isEmpty);

          expect(
            sendComposerCancel,
            findsOneWidget,
            reason: 'an uncommitted upload is cancellable',
          );
          await tester.tap(sendComposerCancel);
          await pumpSendFrames(tester);
          final abortedBeforeCommit = server.abortedUploads.toList();
          upload.complete();
          await pumpSendFrames(tester);

          expect(abortedBeforeCommit, [
            sendTestPhoto,
          ], reason: 'Cancel interrupts the HTTP upload');
          expect(
            server.committedIds,
            isEmpty,
            reason: 'releasing the gate cannot commit a cancelled send',
          );
          expect(room.state.messages, isEmpty);
          expect(sendComposerText(tester), 'A map for tomorrow');
          expect(
            tester
                .widget<PendingAttachmentPreview>(
                  find.byType(PendingAttachmentPreview),
                )
                .upload
                .fileName,
            sendTestPhoto,
          );
          expect(sendComposerProgress, findsNothing);
        } finally {
          if (!upload.isCompleted) {
            // On the red baseline Cancel is absent. Drain the in-flight response
            // before closing the cubit, without replacing the failing assertion.
            upload.complete();
            await pumpSendFrames(tester);
          }
          await room.close();
        }
      });
    },
  );

  testWidgets(
    'a committed message offers no Cancel while its second photo is still uploading',
    (tester) async {
      await usePhoneSurface(tester);
      final server = _TrailingUploadGate();
      final clipboard = SendPhotoClipboard();
      final session = RoomSendHarness(server);
      await session.register(clipboard: clipboard);
      final room = session.newRoom();
      addTearDown(room.close);
      await session.mount(tester, room);
      final previews = find.byType(PendingAttachmentPreview);
      await attachSendTestPhoto(tester);
      await pumpUntilSendState(tester, () => previews.evaluate().length == 1);
      const secondPhoto = 'site.png';
      clipboard.fileName = secondPhoto;
      await attachSendTestPhoto(tester);
      await pumpUntilSendState(tester, () => previews.evaluate().length == 2);
      expect(previews, findsNWidgets(2));

      const body = 'Two views of the site';
      try {
        await enterRoomSend(tester, body);
        await pumpUntilSendState(
          tester,
          () => server.trailingUploads.isNotEmpty,
        );
        final committed = server.committed.single;
        expect(committed.body, body);
        expect(server.requests.single.upload?.fileName, sendTestPhoto);
        // The extra upload already knows the server ID, so createMessage has
        // returned. The extra upload's response is still withheld.
        expect(server.trailingUploads, [
          (messageId: committed.id, fileName: secondPhoto),
        ]);
        expect(server.finishUpload.isCompleted, isFalse);
        expect(sendComposerCancel, findsNothing);
        expect(
          inSendComposer(find.byTooltip(sendTestCopy.buttonCancel)),
          findsNothing,
        );
        expect(
          sendComposerProgress,
          findsOneWidget,
          reason: 'the committed send is still uploading its second photo',
        );
      } finally {
        server.finishUpload.complete();
        await pumpSendFrames(tester);
      }
      expect(sendComposerProgress, findsNothing);
      expect(room.state.messages.single.id, server.committed.single.id);
    },
  );
}
