import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/ui/message/discussion_read_only_message.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import 'room_cubit_fakes.dart';

void main() {
  group('RoomCubit discussion write guard', () {
    test('sendMessage no-ops when closed without calling repository', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      );
      final effects = FakeUiEffectPort();
      final cubit = roomCubitForTest(fakeRoom, effects: effects);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);
      cubit.syncBeaconStatus(BeaconStatus.closed);
      final before = cubit.state.messages.length;

      expect(await cubit.sendMessage(body: 'hello'), isFalse);
      expect(fakeRoom.createMessageCalls, 0);
      expect(cubit.state.messages.length, before);
      expect(
        effects.emitted.whereType<ShowMessage>().single.message,
        isA<DiscussionReadOnlyMessage>(),
      );
    });

    test('sendMessage still works when status null (server decides)', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      );
      final cubit = roomCubitForTest(fakeRoom);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);
      expect(cubit.state.beaconStatus, isNull);

      expect(await cubit.sendMessage(body: 'hello'), isTrue);
      expect(fakeRoom.createMessageCalls, 1);
    });

    test('syncBeaconStatus clears replyTarget when locking', () async {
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
      cubit.syncBeaconStatus(BeaconStatus.open);
      cubit.startReplyTo(target);
      expect(cubit.state.replyTarget?.id, target.id);

      cubit.syncBeaconStatus(BeaconStatus.closed);
      expect(cubit.state.replyTarget, isNull);
      expect(cubit.state.canWriteDiscussion, isFalse);
    });

    test(
      'locking an already loaded Discussion keeps the latest page through refresh',
      () async {
        registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
        RoomMessage message(String id, int minute, String body) => RoomMessage(
          id: id,
          beaconId: kRoomCubitFakeBeaconId,
          authorId: 'other',
          body: body,
          createdAt: DateTime.utc(2026, 6, 30, 12, minute),
        );
        final first = message('m1', 0, 'The tools are ready.');
        final second = message('m2', 1, 'The work is done.');
        final repo = FakeBeaconThreadsRepository(userId: kRoomCubitFakeMyUserId)
          ..messages = [first, second];
        final cubit = roomCubitForTest(repo);
        addTearDown(cubit.close);
        await awaitRoomCubitLoad(cubit).timeout(const Duration(seconds: 5));
        cubit.syncBeaconStatus(BeaconStatus.reviewOpen);

        List<String> ids(Iterable<RoomMessage> messages) => [
          for (final m in messages) m.id,
        ];
        final before = ids(cubit.state.messages);
        expect(before, unorderedEquals(['m1', 'm2']));
        cubit.syncBeaconStatus(BeaconStatus.closed);
        expect(cubit.state.canWriteDiscussion, isFalse);
        expect(
          ids(cubit.state.messages),
          before,
          reason: 'Closing must not clear or replace the loaded page',
        );

        final close = message('close-event', 2, '').copyWith(
          systemMessageKind: BeaconRoomSystemMessageKind.statusChanged,
          systemPayloadJson:
              '{"version":1,"fromStatus":5,"toStatus":6,"reason":"authorCloseNow"}',
        );
        final refreshed = cubit.stream.firstWhere(
          (state) => ids(state.messages).contains(close.id),
        );
        repo
          ..messages = [first, second, close]
          ..emitInvalidation(
            BeaconRoomEntityType.roomMessage,
            messageId: close.id,
          );
        try {
          final after = await refreshed.timeout(const Duration(seconds: 3));
          expect(ids(after.messages).where((id) => id != close.id), before);
          expect(ids(after.messages).where((id) => id == close.id), [close.id]);
        } on TimeoutException {
          fail(
            'The read-only room must refresh its latest page to include the persisted close line',
          );
        }
      },
    );

    test('reviewOpen remains writable', () async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      final fakeRoom = FakeBeaconThreadsRepository(
        userId: kRoomCubitFakeMyUserId,
      );
      final cubit = roomCubitForTest(fakeRoom);
      addTearDown(cubit.close);

      await awaitRoomCubitLoad(cubit);
      cubit.syncBeaconStatus(BeaconStatus.reviewOpen);

      expect(await cubit.sendMessage(body: 'still ok'), isTrue);
      expect(fakeRoom.createMessageCalls, 1);
    });
  });
}
