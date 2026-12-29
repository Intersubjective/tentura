import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'room_cubit_fakes.dart';
import 'support/room_body_harness.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

final _longDraft = '${'x' * 3197}e\u0301🇺🇦👨‍👩‍👧‍👦';
final _count = inSendComposer(find.text('3200/4000'));
final _send = find.byKey(TestIds.key(TestIds.roomMessageSend));

void main() {
  testWidgets(
    'a queued message stays visibly pending while the next draft is edited',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final gate = Completer<void>();
      final server = RecordingRoomSendRepository()
        ..createMessageGate = gate
        ..participants = [
          for (final profile in [
            const Profile(id: kRoomCubitFakeMyUserId, displayName: 'Я'),
            const Profile(id: 'another-member', displayName: 'Анна'),
          ])
            roomBodyAdmittedParticipant(
              beaconId: kRoomCubitFakeBeaconId,
              profile: profile,
            ),
        ];
      final session = RoomSendHarness(server);
      await session.register();
      final room = session.newRoom();
      addTearDown(room.close);
      await session.mount(tester, room);
      final pending = find.byTooltip(sendTestCopy.beaconRoomReceiptPending);
      try {
        await enterRoomSend(tester, 'First message');
        await enterRoomSend(tester, 'Queued message');
        await tester.enterText(sendComposerField, _longDraft);
        await pumpSendFrames(tester);

        expect(server.requests.map((request) => request.body), [
          'First message',
        ]);
        expect(server.committed, isEmpty);
        expect(pending, findsNWidgets(2));
        expect(sendComposerText(tester), _longDraft);
        final countWhilePending = _count.evaluate().length;

        gate.complete();
        await pumpSendFrames(tester);
        expect(server.committed.map((message) => message.body), [
          'First message',
          'Queued message',
        ]);
        expect(pending, findsNothing);
        expect(sendComposerText(tester), _longDraft);
        expect(
          countWhilePending,
          1,
          reason: 'the draft count stays visible while sends are pending',
        );
        expect(_count, findsOneWidget);
      } finally {
        if (!gate.isCompleted) {
          gate.complete();
          await pumpSendFrames(tester);
        }
      }
    },
  );

  for (final refused in [false, true]) {
    testWidgets(
      refused
          ? 'a refused photo send restores the caption, photo and count'
          : 'a pending photo shows progress and Cancel restores the caption, photo and count',
      (tester) async {
        await usePhoneSurface(tester);
        final upload = Completer<void>();
        final server = RoomSendWire()..beforeUploadCommit = upload;
        await server.run(tester, (repo) async {
          repo.participants = [
            for (final profile in [
              const Profile(id: roomHintWireViewerId, displayName: 'Я'),
              const Profile(id: 'another-member', displayName: 'Анна'),
            ])
              roomBodyAdmittedParticipant(
                beaconId: kRoomCubitFakeBeaconId,
                profile: profile,
              ),
          ];
          final session = RoomSendHarness(repo);
          await session.register(userId: roomHintWireViewerId);
          final room = session.newRoom();
          try {
            await session.mount(tester, room);
            await attachSendTestPhoto(tester);
            final preview = find.byType(PendingAttachmentPreview);
            expect(preview, findsOneWidget);
            await tester.enterText(sendComposerField, _longDraft);
            await tester.pump();
            await tester.tap(_send);
            await pumpSendFrames(tester);

            expect(server.uploadedFiles, [sendTestPhoto]);
            expect(server.committedIds, isEmpty);
            expect(
              find.byTooltip(sendTestCopy.beaconRoomReceiptPending),
              findsOneWidget,
            );
            expect(
              inSendComposer(find.text(sendTestCopy.beaconRoomSendUploading)),
              findsOneWidget,
            );
            expect(sendComposerProgress, findsOneWidget);
            expect(sendComposerCancel.hitTestable(), findsOneWidget);
            expect(sendComposerText(tester), isEmpty);
            expect(_count, findsNothing);

            if (refused) {
              server.refuseClosedRoom = true;
            } else {
              await tester.tap(sendComposerCancel);
              await pumpSendFrames(tester);
              expect(server.abortedUploads, [sendTestPhoto]);
            }
            upload.complete();
            await pumpSendFrames(tester);

            expect(server.committedIds, isEmpty);
            expect(
              find.byTooltip(sendTestCopy.beaconRoomReceiptPending),
              findsNothing,
            );
            expect(sendComposerCancel, findsNothing);
            expect(sendComposerProgress, findsNothing);
            expect(sendComposerText(tester), _longDraft);
            expect(
              tester.widget<PendingAttachmentPreview>(preview).upload.fileName,
              sendTestPhoto,
            );
            expect(_count, findsOneWidget);
          } finally {
            if (!upload.isCompleted) {
              upload.complete();
              await pumpSendFrames(tester);
            }
            await tester.pumpWidget(const SizedBox.shrink());
            await room.close();
          }
        });
      },
    );
  }

  testWidgets('a refused text-only send restores the draft and its count', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final server = RoomSendWire()..refuseClosedRoom = true;
    await server.run(tester, (repo) async {
      final session = RoomSendHarness(repo);
      await session.register(userId: roomHintWireViewerId);
      final room = session.newRoom();
      try {
        await session.mount(tester, room);
        final preview = find.byType(PendingAttachmentPreview);
        expect(preview, findsNothing);
        await tester.enterText(sendComposerField, _longDraft);
        await tester.pump();
        await tester.tap(_send);
        await pumpSendFrames(tester);

        expect(server.writes.single.variables['body'], _longDraft);
        expect(server.uploadedFiles, isEmpty);
        expect(server.committedIds, isEmpty);
        expect(
          inSendComposer(find.text(sendTestCopy.beaconRoomMessageReadOnlyHint)),
          findsOneWidget,
        );
        expect(sendComposerText(tester), _longDraft);
        expect(preview, findsNothing);
        expect(_count, findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await room.close();
      }
    });
  });

  for (final offline in [false, true]) {
    testWidgets(
      'Retry after ${offline ? 'an offline failure' : 'an unconfirmed send'} '
      'resends the original without replacing the new draft or its count',
      (tester) async {
        await usePhoneSurface(tester);
        final server = RecordingRoomSendRepository()
          ..createMessageError = offline
              ? const ConnectionUplinkException()
              : const RequestTimeoutException();
        final session = RoomSendHarness(server);
        await session.register();
        final room = session.newRoom();
        addTearDown(room.close);
        await session.mount(tester, room);
        if (offline) session.disconnect();
        const original = 'Original message';
        await enterRoomSend(tester, original);
        await pumpSendFrames(tester);

        expect(server.requests.single.body, original);
        expect(server.committed, isEmpty);
        final notice = inSendComposer(
          find.text(
            offline
                ? sendTestCopy.beaconRoomSendFailedOffline
                : sendTestCopy.beaconRoomSendUnconfirmed,
          ),
        );
        final retry = inSendComposer(
          find.text(sendTestCopy.beaconRoomSendRetry),
        );
        expect(notice, findsOneWidget);
        await tester.enterText(sendComposerField, _longDraft);
        await tester.pump();
        expect(retry.hitTestable(), findsOneWidget);
        server.createMessageError = null;
        await tester.tap(retry);
        await pumpSendFrames(tester);

        expect(server.requests, hasLength(2));
        expect(server.requests.last, server.requests.first);
        expect(server.committed.single.body, original);
        expect(notice, findsNothing);
        expect(retry, findsNothing);
        expect(sendComposerText(tester), _longDraft);
        expect(_count, findsOneWidget);
      },
    );
  }
}
