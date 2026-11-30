import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';

import '../../support/burst_coalescer_test_timing.dart';
import '../../support/test_realtime_sync.dart';
import 'room_cubit_fakes.dart';

RoomMessage _message(String id, int minute) => RoomMessage(
  id: id,
  beaconId: kRoomCubitFakeBeaconId,
  authorId: 'other',
  author: const Profile(id: 'other', displayName: 'Another participant'),
  body: 'Reply $id',
  createdAt: DateTime.utc(2026, 1, 1, 12, minute),
);

class _MessageLinkRepository extends FakeBeaconThreadsRepository {
  _MessageLinkRepository() : super(userId: kRoomCubitFakeMyUserId) {
    messages = [_message('visible', 1)];
    fetchMessageTargetsById['old'] = _message('old', 0);
  }

  final lookedUpIds = <String>[];

  @override
  Future<RoomMessage?> fetchMessageTarget({
    required String beaconId,
    required String messageId,
  }) {
    lookedUpIds.add(messageId);
    return super.fetchMessageTarget(beaconId: beaconId, messageId: messageId);
  }
}

Iterable<String> _messageIds(RoomCubit room) =>
    room.state.messages.map((message) => message.id);

Future<void> _openOlderReply(RoomCubit room, {String id = 'old'}) async {
  expect(_messageIds(room), isNot(contains(id)));
  final scrollRequested = room.stream
      .firstWhere((state) => state.scrollToMessageId == id)
      .timeout(burstCoalescerSettleTimeout);
  room.prepareThreadScroll(messageId: id);
  await scrollRequested;
  expect(_messageIds(room), contains(id));
}

enum _Refresh { messageInvalidation, reload, realtimeCatchUp }

String _messageBody(RoomCubit room, String id) =>
    room.state.messages.singleWhere((message) => message.id == id).body;

const _editedReplyBody = 'Edited old reply';

void main() {
  group('Refreshing pinned off-page replies', () {
    late _MessageLinkRepository repo;
    late RoomCubit room;
    late void Function() catchUp;

    setUp(() async {
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      repo = _MessageLinkRepository();
      final realtime = buildTestRealtimeSync();
      catchUp = realtime.port.emitCatchUp;
      addTearDown(realtime.port.dispose);
      room = roomCubitForTest(repo, realtimeSyncCase: realtime.case_);
      addTearDown(room.close);
      await awaitRoomCubitLoad(room).timeout(burstCoalescerSettleTimeout);
      expect(_messageIds(room), ['visible']);
    });

    Future<void> openLink() async {
      await _openOlderReply(room);
      expect(_messageBody(room, 'old'), 'Reply old');
      expect(room.state.pinnedJumpMessageIds, ['old']);
      room.clearScrollToMessageTarget();
      expect(room.state.scrollToMessageId, isNull);
    }

    void editOldReply() {
      repo.fetchMessageTargetsById['old'] = repo.fetchMessageTargetsById['old']!
          .copyWith(body: _editedReplyBody);
    }

    Map<String, List<String>> snapshot() => {
      'messages': _messageIds(room).toList(),
      'pins': room.state.pinnedJumpMessageIds,
    };
    const withoutOldReply = {
      'messages': ['visible'],
      'pins': <String>[],
    };

    Future<void> refreshMessages(_Refresh trigger) async {
      // A change to the visible row lets the asynchronous refresh tests wait
      // for a published page without relying on the pin update under test.
      const refreshedBody = 'Edited visible reply';
      repo.messages = [repo.messages.single.copyWith(body: refreshedBody)];
      switch (trigger) {
        case _Refresh.reload:
          await room.reloadMessages(silent: true);
        case _Refresh.messageInvalidation:
        case _Refresh.realtimeCatchUp:
          final refreshed = room.stream
              .firstWhere(
                (state) => state.messages.any(
                  (message) =>
                      message.id == 'visible' && message.body == refreshedBody,
                ),
              )
              .timeout(burstCoalescerSettleTimeout);
          if (trigger == _Refresh.messageInvalidation) {
            repo.emitInvalidation(BeaconRoomEntityType.roomMessage);
          } else {
            catchUp();
          }
          await refreshed;
      }
      expect(_messageBody(room, 'visible'), refreshedBody);
    }

    for (final (refresh, description) in [
      (_Refresh.messageInvalidation, 'A room-message invalidation'),
      (_Refresh.reload, 'A silent room reload'),
      (_Refresh.realtimeCatchUp, 'A realtime catch-up'),
    ]) {
      test(
        '$description updates a linked reply without scrolling again',
        () async {
          await openLink();
          editOldReply();

          final refreshStates = <RoomState>[];
          final subscription = room.stream.listen(refreshStates.add);
          addTearDown(subscription.cancel);
          await refreshMessages(refresh);
          await pumpHintDelivery();

          expect(refreshStates, isNotEmpty);
          expect(
            refreshStates.map((state) => state.scrollToMessageId),
            everyElement(isNull),
            reason: 'No state emitted during refresh may request a scroll.',
          );
          expect(room.state.pinnedJumpMessageIds, ['old']);
          expect(room.state.scrollToMessageId, isNull);
          expect(_messageBody(room, 'old'), _editedReplyBody);
        },
      );

      test('$description drops a linked reply after a missed delete', () async {
        await openLink();
        repo.fetchMessageTargetsById.remove('old');

        await refreshMessages(refresh);

        expect(snapshot(), withoutOldReply);
      });
    }

    test(
      'A silent reload updates a pinned reply opened by tapping a reply',
      () async {
        expect(await room.jumpToRepliedMessage('old'), isTrue);
        expect(room.state.pinnedJumpMessageIds, ['old']);
        expect(_messageBody(room, 'old'), 'Reply old');
        room.clearScrollToMessageTarget();
        editOldReply();

        await room.reloadMessages(silent: true);

        expect(room.state.pinnedJumpMessageIds, ['old']);
        expect(_messageBody(room, 'old'), _editedReplyBody);
      },
    );

    test(
      'A silent reload drops a reply jump target after a missed delete',
      () async {
        expect(await room.jumpToRepliedMessage('old'), isTrue);
        expect(room.state.pinnedJumpMessageIds, ['old']);
        expect(_messageIds(room), ['old', 'visible']);
        room.clearScrollToMessageTarget();
        repo.fetchMessageTargetsById.remove('old');

        await room.reloadMessages(silent: true);

        expect(snapshot(), withoutOldReply);
      },
    );

    test(
      'A silent reload drops the missing pin and preserves the surviving pin order',
      () async {
        repo.fetchMessageTargetsById['older'] = _message('older', -1);
        await openLink();
        await _openOlderReply(room, id: 'older');
        final pinsBeforeRefresh = room.state.pinnedJumpMessageIds;
        expect(pinsBeforeRefresh, ['old', 'older']);
        room.clearScrollToMessageTarget();
        editOldReply();
        repo.fetchMessageTargetsById.remove('older');

        final pinOrdersDuringRefresh = <List<String>>[];
        final subscription = room.stream.listen((state) {
          pinOrdersDuringRefresh.add(state.pinnedJumpMessageIds);
        });
        addTearDown(subscription.cancel);
        await room.reloadMessages(silent: true);
        await pumpHintDelivery();

        expect(snapshot(), {
          'messages': ['old', 'visible'],
          'pins': ['old'],
        });
        expect(pinOrdersDuringRefresh, isNotEmpty);
        expect(
          pinOrdersDuringRefresh,
          everyElement(anyOf(equals(pinsBeforeRefresh), equals(['old']))),
          reason: 'The surviving pin must stay first throughout the reload.',
        );
        expect(_messageBody(room, 'old'), _editedReplyBody);
      },
    );

    test(
      'A deleted linked reply stays absent across consecutive silent reloads',
      () async {
        await openLink();
        repo.fetchMessageTargetsById.remove('old');

        await room.reloadMessages(silent: true);
        final firstRefresh = snapshot();
        await room.reloadMessages(silent: true);

        expect(firstRefresh, withoutOldReply);
        expect(snapshot(), withoutOldReply);
      },
    );
  });

  group('Room message links', () {
    setUp(() => registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId));

    test(
      'only a linked reply outside the first page is looked up and pinned',
      () async {
        final repo = _MessageLinkRepository()
          ..messages = [_message('visible', 1), _message('recent', 2)];
        final room = roomCubitForTest(repo);
        addTearDown(room.close);
        await awaitRoomCubitLoad(room).timeout(burstCoalescerSettleTimeout);

        expect(_messageIds(room), ['visible', 'recent']);
        room.prepareThreadScroll(messageId: 'recent');
        expect(room.state.scrollToMessageId, 'recent');
        expect(room.state.pinnedJumpMessageIds, isNot(contains('recent')));
        expect(repo.lookedUpIds, isEmpty);
        room.clearScrollToMessageTarget();

        await _openOlderReply(room);
        expect(room.state.scrollToMessageId, 'old');
        expect(repo.lookedUpIds, ['old']);
        expect(room.state.pinnedJumpMessageIds, ['old']);
      },
    );

    for (final (refresh, description) in [
      (_Refresh.messageInvalidation, 'a room-message invalidation'),
      (_Refresh.reload, 'a silent room reload'),
      (_Refresh.realtimeCatchUp, 'a realtime catch-up'),
    ]) {
      test(
        '$description retains the linked reply without requesting a second scroll',
        () async {
          final repo = _MessageLinkRepository();
          final realtime = buildTestRealtimeSync();
          addTearDown(realtime.port.dispose);
          final room = roomCubitForTest(repo, realtimeSyncCase: realtime.case_);
          addTearDown(room.close);
          await awaitRoomCubitLoad(room).timeout(burstCoalescerSettleTimeout);
          await _openOlderReply(room);
          room.clearScrollToMessageTarget();
          expect(room.state.scrollToMessageId, isNull);

          // Keep the same page membership but observe a changed row so the
          // assertions run only after the refreshed page has reached the cubit.
          const refreshedBody = 'Edited visible reply';
          repo.messages = [repo.messages.single.copyWith(body: refreshedBody)];
          final refreshed = room.stream
              .firstWhere(
                (state) => state.messages.any(
                  (message) =>
                      message.id == 'visible' && message.body == refreshedBody,
                ),
              )
              .timeout(burstCoalescerSettleTimeout);
          final repeatedScrolls = <String>[];
          final subscription = room.stream.listen((state) {
            if (state.scrollToMessageId case final id?) repeatedScrolls.add(id);
          });
          addTearDown(subscription.cancel);
          switch (refresh) {
            case _Refresh.messageInvalidation:
              repo.emitInvalidation(BeaconRoomEntityType.roomMessage);
            case _Refresh.reload:
              await room.reloadMessages(silent: true);
            case _Refresh.realtimeCatchUp:
              realtime.port.emitCatchUp();
          }
          await refreshed;

          expect(room.state.scrollToMessageId, isNull);
          expect(repeatedScrolls, isEmpty);
          expect(
            {
              'loaded messages': _messageIds(room),
              'pinned messages': room.state.pinnedJumpMessageIds,
            },
            {
              'loaded messages': ['old', 'visible'],
              'pinned messages': ['old'],
            },
          );
        },
      );
    }

    test(
      'reopening the chat without the link drops the pinned reply',
      () async {
        final repo = _MessageLinkRepository();
        final linkedRoom = roomCubitForTest(repo);
        addTearDown(() async {
          if (!linkedRoom.isClosed) await linkedRoom.close();
        });
        await awaitRoomCubitLoad(
          linkedRoom,
        ).timeout(burstCoalescerSettleTimeout);
        await _openOlderReply(linkedRoom);
        final pinsBeforeLeaving = linkedRoom.state.pinnedJumpMessageIds;
        await linkedRoom.close();

        final reopenedRoom = roomCubitForTest(repo);
        addTearDown(reopenedRoom.close);
        await awaitRoomCubitLoad(
          reopenedRoom,
        ).timeout(burstCoalescerSettleTimeout);

        expect(_messageIds(reopenedRoom), ['visible']);
        expect(reopenedRoom.state.pinnedJumpMessageIds, isEmpty);
        expect(pinsBeforeLeaving, ['old']);
      },
    );
  });
}
