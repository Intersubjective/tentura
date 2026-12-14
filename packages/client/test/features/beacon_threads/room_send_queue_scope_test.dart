import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/exception/generic_exception.dart';

import 'room_cubit_fakes.dart';
import 'support/room_send_harness.dart';

void main() {
  for (final switchAccount in [true, false]) {
    testWidgets(
      'reconnect retries only the current ${switchAccount ? 'account’s' : 'room’s'} send',
      (tester) async {
        final server = RecordingRoomSendRepository()
          ..createMessageError = const ConnectionUplinkException();
        final session = RoomSendHarness(server);
        await session.register();
        final first = session.newRoom();
        await session.mount(tester, first);
        final offline = inSendComposer(
          find.text(sendTestCopy.beaconRoomSendFailedOffline),
        );
        final retry = inSendComposer(
          find.text(sendTestCopy.beaconRoomSendRetry),
        );
        session.disconnect();
        await enterRoomSend(tester, 'Only for the previous chat');
        await pumpSendFrames(tester);
        final stale = server.requests.single;
        expect(stale.key, isNotNull);
        expect(offline, findsOneWidget);
        expect(retry, findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await first.close();

        const otherUser = 'other-account';
        final userId = switchAccount ? otherUser : kRoomCubitFakeMyUserId;
        final roomId = switchAccount ? kRoomCubitFakeBeaconId : 'other-room';
        if (switchAccount) session.switchAccount(userId);
        final second = session.newRoom(roomId: roomId);
        addTearDown(second.close);
        await session.mount(tester, second);
        expect(second.state.myUserId, userId);
        expect(offline, findsNothing);
        expect(retry, findsNothing);
        expect(sendComposerText(tester), isEmpty);
        expect(second.state.messages, isEmpty);

        // A failure in the current scope is the positive control: observing no
        // stale write alone could pass if reconnect never retried anything.
        session.disconnect(userId: userId, epoch: 2);
        await enterRoomSend(tester, 'Only for this chat');
        await pumpSendFrames(tester);
        final current = server.requests.last;
        expect(current.room, roomId);
        expect(current.key, isNot(stale.key));
        expect(offline, findsOneWidget);
        server.createMessageError = null;
        session.reconnect(userId: userId, epoch: 3);
        await pumpSendFrames(tester);
        expect(server.requests.where((r) => r.key == stale.key), [stale]);
        expect(server.requests.map((r) => (r.room, r.body, r.key)), [
          (stale.room, stale.body, stale.key),
          (roomId, current.body, current.key),
          (roomId, current.body, current.key),
        ]);
        expect(server.committed.single.body, current.body);
        expect(offline, findsNothing);
        expect(retry, findsNothing);
      },
    );
  }

  testWidgets(
    'a late upload failure from another account is neither shown nor retried',
    (tester) async {
      final upload = Completer<void>();
      final server = RecordingRoomSendRepository()..createMessageGate = upload;
      final session = RoomSendHarness(server);
      await session.register();
      final oldRoom = session.newRoom();
      await session.mount(tester, oldRoom);

      Object? escapedFailure;
      var oldSendFinished = false;
      unawaited(
        oldRoom
            .sendMessage(
              body: 'Private to the previous account',
              uploads: [roomCubitFakeUpload('previous-account.pdf')],
            )
            .then<void>(
              (_) {
                oldSendFinished = true;
              },
              onError: (Object error, StackTrace _) {
                escapedFailure = error;
                oldSendFinished = true;
              },
            ),
      );
      await tester.pump();
      final previous = server.requests.single;
      expect(previous.key, isNotNull);
      expect(server.committed, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await oldRoom.close();
      const newAccount = 'new-account';
      session.switchAccount(newAccount);
      final currentRoom = session.newRoom();
      addTearDown(currentRoom.close);
      await session.mount(tester, currentRoom);
      expect(currentRoom.state.myUserId, newAccount);
      expect(currentRoom.state.messages, isEmpty);
      expect(sendComposerProgress, findsNothing);

      session.disconnect(userId: newAccount);
      server.createMessageError = const ConnectionUplinkException();
      upload.complete();
      await pumpSendFrames(tester);
      expect(
        oldSendFinished,
        isTrue,
        reason: 'the old transport response settled',
      );
      server.createMessageError = null;
      session.reconnect(userId: newAccount);
      await pumpSendFrames(tester);
      expect(server.requests, [previous]);
      expect(
        inSendComposer(find.text(sendTestCopy.beaconRoomSendRetry)),
        findsNothing,
      );
      expect(currentRoom.state.messages, isEmpty);
      expect(sendComposerText(tester), isEmpty);
      expect(
        escapedFailure,
        isNull,
        reason: 'a disposed route must not leak a late failure',
      );
    },
  );
}
