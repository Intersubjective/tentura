import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_threads/ui/widget/mention_suggestions_overlay.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'room_cubit_fakes.dart';
import 'support/room_send_harness.dart';

void main() {
  group('Room composer failure recovery', () {
    testWidgets(
      'Retry reaches the offline send after a read-only draft is restored',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final server = RecordingRoomSendRepository()
          ..createMessageError = readOnlyRoomSendError;
        late RecordingRoomSendCase sends;
        final session = RoomSendHarness(
          server,
          buildCase: (realtime) =>
              sends = RecordingRoomSendCase(server, realtime),
        );
        await session.register();
        final room = session.newRoom();
        addTearDown(room.close);
        await session.mount(tester, room);
        final retry = inSendComposer(
          find.text(sendTestCopy.beaconRoomSendRetry),
        );

        const firstBody = 'Первый текст';
        await enterRoomSend(tester, firstBody);
        await pumpSendFrames(tester);
        final first = sends.attempts.single;
        expect(first.key, isNotNull);
        expect(first.body, firstBody);
        expect(sendComposerText(tester), firstBody);
        expect(
          room.state.outbox!.restore,
          isNull,
          reason: 'the composer acknowledged the restore',
        );
        expect(
          retry,
          findsNothing,
          reason: 'a read-only refusal offers no Retry',
        );

        server.createMessageError = const ConnectionUplinkException();
        const secondBody = 'Второй текст';
        await enterRoomSend(tester, secondBody);
        await pumpSendFrames(tester);
        expect(sends.attempts, hasLength(2));
        final second = sends.attempts.last;
        expect(second.body, secondBody);
        expect(second.key, isNotNull);
        expect(second.key, isNot(first.key));
        expect(server.committed, isEmpty);

        final offline = inSendComposer(
          find.byWidgetPredicate(
            (w) =>
                w is TenturaNotice &&
                w.message == sendTestCopy.beaconRoomSendFailedOffline,
          ),
        );
        expect(offline, findsOneWidget);
        expect(
          find.descendant(
            of: offline,
            matching: find.text(sendTestCopy.beaconRoomSendFailedOffline),
          ),
          findsOneWidget,
        );
        final retryOffline = find
            .descendant(
              of: offline,
              matching: find.text(sendTestCopy.beaconRoomSendRetry),
            )
            .hitTestable();
        expect(retryOffline, findsOneWidget);
        expect(tester.takeException(), isNull);
        server.createMessageError = null;
        await tester.tap(retryOffline);
        await pumpSendFrames(tester);
        expect(sends.attempts.map((send) => (send.key, send.isRetry)), [
          (first.key, false),
          (second.key, false),
          (second.key, true),
        ]);
        expect(server.committed.single.body, secondBody);
        expect(retry, findsNothing);
      },
    );

    for (final readOnly in [false, true]) {
      testWidgets(
        readOnly
            ? 'a read-only refusal restores the photo, reply, fact quote and mention'
            : 'cancelling an upload restores the photo, reply, fact quote and mention',
        (tester) async {
          await usePhoneSurface(tester);
          const beaconId = kRoomCubitFakeBeaconId;
          final createdAt = DateTime.utc(2026);
          const alina = 'alina-user';
          final target = RoomMessage(
            id: 'reply-target',
            beaconId: beaconId,
            authorId: alina,
            author: const Profile(id: alina, displayName: 'Алина'),
            body: 'Где встретимся?',
            createdAt: createdAt,
          );
          final fact = BeaconFactCard(
            id: 'meeting-fact',
            beaconId: beaconId,
            factText: 'Встречаемся у входа',
            pinnedBy: alina,
            pinnedByTitle: 'Алина',
            visibility: BeaconFactCardVisibilityBits.room,
            status: BeaconFactCardStatusBits.active,
            createdAt: createdAt,
            revisionSeq: 7,
          );
          final response = Completer<void>();
          final server =
              FakeBeaconThreadsRepository(userId: kRoomCubitFakeMyUserId)
                ..messages = [target]
                ..participants = [
                  BeaconParticipant(
                    id: 'alina-participant',
                    beaconId: beaconId,
                    userId: alina,
                    userTitle: 'Алина',
                    role: 0,
                    status: 0,
                    roomAccess: RoomAccessBits.admitted,
                    createdAt: createdAt,
                    updatedAt: createdAt,
                  ),
                ]
                ..createMessageGate = response
                ..createMessageError = readOnly
                    ? readOnlyRoomSendError
                    : const ConnectionUplinkException();
          late RecordingRoomSendCase sends;
          final session = RoomSendHarness(
            server,
            buildCase: (realtime) =>
                sends = RecordingRoomSendCase(server, realtime, facts: [fact]),
          );
          await session.register();
          final room = session.newRoom();
          addTearDown(room.close);
          await session.mount(tester, room);
          room
            ..startReplyTo(target)
            ..setPendingQuotedFact(fact);
          await tester.pump();
          await attachSendTestPhoto(tester);

          final replyBanner = inSendComposer(
            find.text(sendTestCopy.beaconRoomReplyingTo('Алина')),
          );
          final factBanner = inSendComposer(
            find.byKey(const ValueKey('quoted-fact-banner')),
          );
          final photo = inSendComposer(find.byType(PendingAttachmentPreview));
          expect(replyBanner, findsOneWidget);
          expect(factBanner, findsOneWidget);
          expect(photo, findsOneWidget);
          final originalUpload = tester
              .widget<PendingAttachmentPreview>(photo)
              .upload;
          final send = inSendComposer(
            find.byTooltip(sendTestCopy.tooltipSendMessage),
          );

          // A handle-less suggestion carries a committed user ID and range.
          await tester.enterText(sendComposerField, '  Для @');
          final suggestion = find
              .descendant(
                of: find.byType(MentionSuggestionsOverlay),
                matching: find.text('Алина'),
              )
              .hitTestable();
          await pumpUntilSendState(
            tester,
            () => suggestion.evaluate().isNotEmpty,
          );
          expect(suggestion, findsOneWidget);
          await tester.tap(suggestion);
          await tester.pump();
          const body = '  Для @Алина ';
          expect(sendComposerText(tester), body);
          try {
            await tester.tap(send);
            await pumpSendFrames(tester);
            final submitted = sends.attempts.single;
            expect(submitted.body, body);
            expect(submitted.uploads, [originalUpload]);
            expect(submitted.replyTo, target.id);
            expect(
              (submitted.factId, submitted.factSeq),
              (fact.id, fact.revisionSeq),
            );
            expect(submitted.mentions, [(userId: alina, start: 4, end: 10)]);
            expect(room.state.replyTarget, isNull);
            expect(room.state.pendingQuotedFact, isNull);
            expect(sendComposerText(tester), isEmpty);
            expect(photo, findsNothing);
            if (!readOnly) {
              expect(sendComposerCancel, findsOneWidget);
              await tester.tap(sendComposerCancel);
            }
          } finally {
            response.complete();
            await pumpSendFrames(tester);
          }

          expect(sendComposerText(tester), body);
          expect(photo, findsOneWidget);
          expect(
            tester.widget<PendingAttachmentPreview>(photo).upload,
            originalUpload,
          );
          final restored = (
            replyPreview: replyBanner.evaluate().length,
            replyTo: room.state.replyTarget?.id,
            quotePreview: factBanner.evaluate().length,
            factId: room.state.pendingQuotedFact?.factCardId,
            factSeq: room.state.pendingQuotedFact?.seq,
          );
          expect(tester.takeException(), isNull);
          // The room can accept writes again; send the restored draft without
          // retyping or reselecting any of its content.
          server.createMessageError = null;
          await tester.tap(send);
          await pumpSendFrames(tester);
          expect(sends.attempts, hasLength(2));
          final submitted = sends.attempts.first;
          final resent = sends.attempts.last;
          expect(
            {
              'restored composer and state': restored,
              'body': resent.body,
              'uploads': resent.uploads,
              'reply to': resent.replyTo,
              'fact revision': (resent.factId, resent.factSeq),
              'committed mentions': resent.mentions,
            },
            {
              'restored composer and state': (
                replyPreview: 1,
                replyTo: target.id,
                quotePreview: 1,
                factId: fact.id,
                factSeq: fact.revisionSeq,
              ),
              'body': submitted.body,
              'uploads': submitted.uploads,
              'reply to': submitted.replyTo,
              'fact revision': (submitted.factId, submitted.factSeq),
              'committed mentions': submitted.mentions,
            },
          );
        },
      );
    }
  });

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
