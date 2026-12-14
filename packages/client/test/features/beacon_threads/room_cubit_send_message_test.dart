import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/room_message.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import 'room_cubit_fakes.dart';
import 'support/room_send_harness.dart';

void main() {
  test(
    'a room accepts sends after profile load but not before load or after an account switch',
    () async {
      final server = RecordingRoomSendRepository();
      final session = RoomSendHarness(server);
      await session.register(userId: '');
      final room = session.newRoom();
      addTearDown(room.close);
      await awaitRoomCubitLoad(room);

      expect(room.state.myUserId, isEmpty);
      final prematureSend = room.enqueueMessage('Before sign in', [], []);
      if (prematureSend != null) await prematureSend;
      final requestsBeforeProfile = server.requests.length;

      session.switchAccount(kRoomCubitFakeMyUserId);
      await Future<void>.delayed(Duration.zero);
      final signedInSend = room.enqueueMessage('hi', [], []);
      final delivered = await signedInSend;

      session.switchAccount('other-account');
      await Future<void>.delayed(Duration.zero);
      final staleSend = room.enqueueMessage(
        'From the previous account room',
        [],
        [],
      );
      if (staleSend != null) await staleSend;

      expect(
        {
          'accepted before profile loaded': prematureSend != null,
          'writes before profile loaded': requestsBeforeProfile,
          'accepted for the signed-in profile': signedInSend != null,
          'delivered for the signed-in profile': delivered,
          'accepted after switching away': staleSend != null,
          'dispatched bodies': server.requests
              .map((request) => request.body)
              .toList(),
          'committed authors': server.committed
              .map((message) => message.authorId)
              .toList(),
        },
        {
          'accepted before profile loaded': false,
          'writes before profile loaded': 0,
          'accepted for the signed-in profile': true,
          'delivered for the signed-in profile': true,
          'accepted after switching away': false,
          'dispatched bodies': ['hi'],
          'committed authors': [kRoomCubitFakeMyUserId],
        },
      );
    },
  );

  group('RoomCubit.sendMessage', () {
    test('returns false for blank input with no uploads', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      );
      final cubit = roomCubitForTest(fakeRoom);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);

      expect(await cubit.sendMessage(body: '   '), isFalse);
      expect(fakeRoom.createMessageCalls, 0);
    });

    test('returns true on success', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      );
      final cubit = roomCubitForTest(fakeRoom);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);

      expect(await cubit.sendMessage(body: 'hello'), isTrue);
      expect(fakeRoom.createMessageCalls, 1);
    });

    test('passes replyToMessageId after startReplyTo', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final target = RoomMessage(
        id: 'msg-target',
        beaconId: kRoomCubitFakeBeaconId,
        authorId: 'other',
        body: 'quoted',
        createdAt: DateTime.utc(2026),
      );
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      )..messages = [target];
      final cubit = roomCubitForTest(fakeRoom);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);
      cubit.startReplyTo(target);

      expect(await cubit.sendMessage(body: 'reply body'), isTrue);
      expect(fakeRoom.createMessageCalls, 1);
      expect(fakeRoom.lastReplyToMessageId, target.id);
    });

    test(
      'returns false when use case throws before message is created',
      () async {
        registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
        final fakeRoom = FakeBeaconThreadsRepository(
          userId: kRoomCubitFakeMyUserId,
        )..createMessageError = StateError('network');
        final effects = FakeUiEffectPort();
        final cubit = roomCubitForTest(fakeRoom, effects: effects);
        addTearDown(cubit.close);

        await awaitRoomCubitLoad(cubit);
        final beforeCount = cubit.state.messages.length;

        expect(await cubit.sendMessage(body: 'hello'), isFalse);
        expect(fakeRoom.createMessageCalls, 1);
        expect(fakeRoom.addAttachmentCalls, 0);
        expect(cubit.state.messages.length, beforeCount);
        expect(effects.emitted, isNotEmpty);
      },
    );

    test(
      'keeps the confirmed message when an extra attachment fails',
      () async {
        registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
        final fakeRoom = FakeBeaconThreadsRepository(
          userId: kRoomCubitFakeMyUserId,
        )..addAttachmentError = StateError('upload failed');
        final effects = FakeUiEffectPort();
        final cubit = roomCubitForTest(fakeRoom, effects: effects);
        addTearDown(cubit.close);

        await awaitRoomCubitLoad(cubit);

        expect(
          await cubit.sendMessage(
            body: 'two files',
            uploads: [
              roomCubitFakeUpload('a.png'),
              roomCubitFakeUpload('b.png'),
            ],
          ),
          isFalse,
        );
        expect(fakeRoom.createMessageCalls, 1);
        expect(fakeRoom.addAttachmentCalls, 1);
        expect(cubit.state.messages.single.id, 'msg-created');
        expect(cubit.state.messages.single.body, 'two files');
        expect(effects.emitted, isNotEmpty);
      },
    );
  });
}
