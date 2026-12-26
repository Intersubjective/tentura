import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/data/service/bookkeeping_refresh_signal.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/features/block/data/repository/block_repository.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/entity/forward_removal.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';

import '../../support/burst_coalescer_test_timing.dart';
import '../../support/eventually.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../block/support/controllable_block_case.dart';

void main() {
  late FakeInboxRepository repo;
  late BeaconThreadsCase beaconRoom;
  late _FakeBeaconThreadsRepository roomRepo;
  late _FakeForwardRepository forwardRepo;
  late _TestRealtimeSyncPort realtimePort;
  late RealtimeSyncCase realtimeSyncCase;
  late InboxCase case_;

  setUp(() {
    repo = FakeInboxRepository();
    roomRepo = _FakeBeaconThreadsRepository();
    forwardRepo = _FakeForwardRepository();
    realtimePort = _TestRealtimeSyncPort();
    realtimeSyncCase = RealtimeSyncCase(realtimePort);
    beaconRoom = _buildTestBeaconThreadsCase(roomRepo: roomRepo);
    case_ = buildTestInboxCase(
      repo,
      beaconRoom,
      forwardRepository: forwardRepo,
      realtimeSyncCase: realtimeSyncCase,
    );
  });

  tearDown(() async {
    await repo.dispose();
    await roomRepo.dispose();
    await forwardRepo.dispose();
    await realtimePort.dispose();
  });

  group('InboxCase.fetch', () {
    test('delegates to repository with userId', () async {
      final items = [
        InboxItem(
          beaconId: 'b1',
          latestForwardAt: DateTime.utc(2026),
        ),
      ];
      repo.fetchResult = items;

      final result = await case_.fetch(userId: 'u1');

      expect(repo.lastFetchUserId, 'u1');
      expect(result, same(items));
    });
  });

  test(
    'cubit dismiss keeps note private; reject uses the communicated path',
    () async {
      repo.fetchResult = [_item(status: InboxItemStatus.watching)];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((state) => state.isSuccess);
      final id = cubit.state.items.single.beaconId;
      await cubit.dismiss(id, note: 'My private note');
      expect(repo.lastDismiss, (beaconId: id, privateNote: 'My private note'));
      expect(repo.lastSetStatus, isNull);
      expect(cubit.state.items.single.privateNote, 'My private note');
      expect(cubit.state.items.single.rejectionMessage, isEmpty);
      expect(cubit.state.items.single.status, InboxItemStatus.rejected);
      await cubit.reject(id, message: 'Cannot help today');
      expect(repo.lastSetStatus?.rejectionMessage, 'Cannot help today');
      expect(cubit.state.items.single.privateNote, 'My private note');
    },
  );

  group('InboxCase.setStatus', () {
    test('delegates beaconId, status, and rejectionMessage', () async {
      await case_.setStatus(
        beaconId: 'b1',
        status: InboxItemStatus.rejected,
        rejectionMessage: 'no thanks',
      );

      expect(repo.lastSetStatus, (
        beaconId: 'b1',
        status: InboxItemStatus.rejected,
        rejectionMessage: 'no thanks',
      ));
    });
  });

  // #664: «Не смогу» on an author invite keeps the dialog's note on the
  // inbox row — one implementation for the Activity card and the banner.
  group('InboxCase.recordInviteDeclineNote', () {
    test('keeps the note as a rejection message', () async {
      await case_.recordInviteDeclineNote(beaconId: 'b1', message: 'Away');

      expect(repo.lastSetStatus, (
        beaconId: 'b1',
        status: InboxItemStatus.rejected,
        rejectionMessage: 'Away',
      ));
    });

    test('an empty note writes nothing', () async {
      await case_.recordInviteDeclineNote(beaconId: 'b1', message: '');

      expect(repo.lastSetStatus, isNull);
    });

    test('a failed write is swallowed', () async {
      repo.setStatusError = Exception('offline');

      await expectLater(
        case_.recordInviteDeclineNote(beaconId: 'b1', message: 'Away'),
        completes,
      );
      expect(repo.lastSetStatus, isNull);
    });
  });

  test(
    'dismiss stores a private note without sending a rejection message',
    () async {
      await case_.dismiss(beaconId: 'b1', privateNote: 'Only for me');
      expect(repo.lastDismiss, (beaconId: 'b1', privateNote: 'Only for me'));
      expect(repo.lastSetStatus, isNull);
    },
  );

  group('InboxCase.dismissTombstone', () {
    test('delegates beaconId and dismissedAt', () async {
      final dismissedAt = DateTime.utc(2026, 3, 15);

      await case_.dismissTombstone(
        beaconId: 'b1',
        dismissedAt: dismissedAt,
      );

      expect(repo.lastDismissTombstone, (
        beaconId: 'b1',
        dismissedAt: dismissedAt,
      ));
    });
  });

  group('InboxCubit.dismissTombstone', () {
    test('delegates to InboxCase and marks item dismissed locally', () async {
      final tombstone = InboxItem(
        beaconId: 'b-tomb',
        latestForwardAt: DateTime.utc(2026),
        status: InboxItemStatus.closedBeforeResponse,
        beforeResponseTerminalAt: DateTime.now().toUtc().subtract(
          const Duration(hours: 1),
        ),
      );
      repo.fetchResult = [tombstone];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((s) => s.isSuccess);

      await cubit.dismissTombstone('b-tomb');

      expect(repo.lastDismissTombstone?.beaconId, 'b-tomb');
      expect(cubit.state.items.single.tombstoneDismissedAt, isNotNull);
      await cubit.close();
    });

    // Owner decision B: answered-forward outcomes stay in For You as
    // dismissible tombstones, and m0183 made **every** outcome kind
    // dismissible server-side. The guard used to read `isTombstoneVisible`,
    // which is statuses 3 and 4 only — so helping, following and declined
    // rows wore a × that did nothing. Each kind is asserted on its own: a
    // guard widened for the one kind that happened to be tested is the shape
    // of defect this plan has hit seven times.
    for (final outcome in const [
      (status: InboxItemStatus.watching, name: 'watching'),
      (status: InboxItemStatus.rejected, name: 'notInterested'),
      (status: InboxItemStatus.closedBeforeResponse, name: 'closed'),
      (status: InboxItemStatus.deletedBeforeResponse, name: 'deleted'),
    ]) {
      test('dismisses the ${outcome.name} outcome', () async {
        repo.fetchResult = [
          InboxItem(
            beaconId: 'b-${outcome.name}',
            latestForwardAt: DateTime.utc(2026),
            status: outcome.status,
          ),
        ];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        await cubit.stream.firstWhere((s) => s.isSuccess);

        await cubit.dismissTombstone('b-${outcome.name}');

        expect(repo.lastDismissTombstone?.beaconId, 'b-${outcome.name}');
        expect(cubit.state.items.single.tombstoneDismissedAt, isNotNull);
        await cubit.close();
      });
    }

    // The helping outcome has no `InboxItemStatus` of its own: the server
    // reads it off the help-offer scope, and `HelpOfferCreated` *removes* the
    // row from this cubit's state. So the × on a helping tombstone lands on a
    // beaconId the cubit does not hold, and the old `indexWhere(...) < 0`
    // early return swallowed it silently.
    test(
      'dismisses the helping outcome, whose row this cubit does not hold',
      () async {
        repo.fetchResult = const [];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        await cubit.stream.firstWhere((s) => s.isSuccess);
        expect(cubit.state.items, isEmpty);

        await cubit.dismissTombstone('b-helping');

        expect(repo.lastDismissTombstone?.beaconId, 'b-helping');
        await cubit.close();
      },
    );

    test(
      'an unanswered forward is not a tombstone and is never dismissed',
      () async {
        repo.fetchResult = [
          InboxItem(
            beaconId: 'b-pinned',
            latestForwardAt: DateTime.utc(2026),
          ),
        ];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        await cubit.stream.firstWhere((s) => s.isSuccess);

        await cubit.dismissTombstone('b-pinned');

        expect(repo.lastDismissTombstone, isNull);
        expect(cubit.state.items.single.tombstoneDismissedAt, isNull);
        await cubit.close();
      },
    );

    test('a tombstone already put away is not dismissed twice', () async {
      repo.fetchResult = [
        InboxItem(
          beaconId: 'b-gone',
          latestForwardAt: DateTime.utc(2026),
          status: InboxItemStatus.watching,
          tombstoneDismissedAt: DateTime.utc(2026, 5),
        ),
      ];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((s) => s.isSuccess);

      await cubit.dismissTombstone('b-gone');

      expect(repo.lastDismissTombstone, isNull);
      await cubit.close();
    });
  });

  group('InboxCase.resolveRoomUnread', () {
    test('delegates to BeaconThreadsCase watermark resolution', () {
      final serverSeenAt = DateTime.utc(2026);
      beaconRoom.observeReadThrough('b1', DateTime.utc(2026, 1, 5));

      expect(
        case_.resolveRoomUnread(
          beaconId: 'b1',
          serverCount: 3,
          serverSeenAt: serverSeenAt,
        ),
        0,
      );
    });
  });

  group('InboxCase.localMutations', () {
    test('emits on repository local mutations', () async {
      final events = <void>[];
      final sub = case_.localMutations.listen(events.add);

      repo.emitLocalMutation();
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      await sub.cancel();
    });

    test('does not emit on read watermark changes', () async {
      final events = <void>[];
      final ids = <String>[];
      final sub = case_.localMutations.listen(events.add);
      final reads = case_.readWatermarkChanges.listen(ids.add);

      beaconRoom.observeReadThrough('b1', DateTime.utc(2026));
      await Future<void>.delayed(Duration.zero);

      expect(events, isEmpty);
      expect(ids, ['b1']);
      await sub.cancel();
      await reads.cancel();
    });
  });

  group('InboxCase.deskRelevantChanges', () {
    test('forwards room invalidation beacon ids', () async {
      final ids = <String>[];
      final sub = case_.deskRelevantChanges.listen(ids.add);

      roomRepo.emitRoomInvalidation(
        const BeaconRoomInvalidation(
          beaconId: 'b-room',
          entityType: BeaconRoomEntityType.roomMessage,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(ids, ['b-room']);
      await sub.cancel();
    });
  });

  group('InboxCubit desk-relevant invalidation', () {
    test(
      'refreshes the inbox once for a burst of request and help-offer hints',
      () async {
        final initialItem = InboxItem(
          beaconId: 'b1',
          latestForwardAt: DateTime.utc(2026),
        );
        repo.fetchResult = [initialItem];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((state) => state.isSuccess);
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.items, [initialItem]);
        final initialFetchCount = repo.fetchCallCount;
        expect(initialFetchCount, 1);

        final refreshedItem = initialItem.copyWith(
          status: InboxItemStatus.watching,
        );
        repo.fetchResult = [refreshedItem];

        // A server hint burst arrives in one turn, without a batch identifier.
        for (final kind in const [
          RealtimeEntityKind.beacon,
          RealtimeEntityKind.participant,
          RealtimeEntityKind.coordinationItem,
          RealtimeEntityKind.inboxItem,
        ]) {
          realtimePort.emitEntityChange(
            RealtimeEntityChange(
              kind: kind,
              aggregateId: 'b1',
              operation: RealtimeOperation.update,
              source: RealtimeChangeSource.serverInvalidation,
            ),
          );
        }
        forwardRepo.emitHelpOfferChange(const HelpOfferInvalidated('b1'));

        await pumpAfterHintBurst();

        expect(cubit.state.items, [refreshedItem]);
        expect(cubit.state.isSuccess, isTrue);
        expect(repo.fetchCallCount, initialFetchCount + 1);
      },
    );

    test('debounces duplicate room changes before refetch', () async {
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((s) => s.isSuccess);
      expect(repo.fetchCallCount, 1);

      roomRepo
        ..emitRoomInvalidation(
          const BeaconRoomInvalidation(
            beaconId: 'b-room',
            entityType: BeaconRoomEntityType.roomMessage,
          ),
        )
        ..emitRoomInvalidation(
          const BeaconRoomInvalidation(
            beaconId: 'b-room',
            entityType: BeaconRoomEntityType.coordinationItem,
          ),
        );

      await pumpAfterHintBurst();

      expect(repo.fetchCallCount, 2);

      await cubit.close();
    });

    test('a read watermark clears room unread without refetching', () async {
      repo.fetchResult = [
        _item(status: InboxItemStatus.watching, roomUnreadCount: 1),
      ];
      final effects = FakeUiEffectPort();
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: effects,
      );
      await cubit.stream.firstWhere((state) => state.isSuccess);
      expect(cubit.state.items.single.roomHints?.roomUnreadCount, 1);
      final reads = repo.fetchCallCount;

      beaconRoom.observeServerReadThrough('b-forward', DateTime.utc(2030));
      await pumpAfterHintBurst();

      expect(cubit.state.items.single.roomHints?.roomUnreadCount, 0);
      expect(repo.fetchCallCount, reads);
      expect(effects.emitted, isEmpty);
      await cubit.close();
    });

    test(
      'remote forward echo refreshes silently without movement nudge',
      () async {
        repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
        final effects = FakeUiEffectPort();
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: effects,
        );
        await cubit.stream.firstWhere((state) => state.isSuccess);
        repo.fetchResult = [_item(status: InboxItemStatus.watching)];

        forwardRepo.emitForwardChange('b-forward');
        await pumpAfterHintBurst();

        expect(cubit.state.items.single.status, InboxItemStatus.watching);
        expect(cubit.state.pendingMovedNudge, isNull);
        expect(effects.emitted, isEmpty);
        await cubit.close();
      },
    );

    test(
      'local forward command to watching stays silent (no movement nudge)',
      () async {
        repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        await cubit.stream.firstWhere((state) => state.isSuccess);
        repo.fetchResult = [_item(status: InboxItemStatus.watching)];

        forwardRepo.emitForwardCommandCompleted('b-forward');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(cubit.state.pendingMovedNudge, isNull);
        await cubit.close();
      },
    );

    test('catch-up silently refreshes the authoritative list', () async {
      repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((state) => state.isSuccess);
      repo.fetchResult = [_item(status: InboxItemStatus.rejected)];

      realtimePort.emitCatchUp();
      await cubit.stream
          .firstWhere(
            (s) => s.items.single.status == InboxItemStatus.rejected,
          )
          .timeout(burstCoalescerSettleTimeout);
      expect(cubit.state.pendingMovedNudge, isNull);
      await cubit.close();
    });

    test('block change silently refreshes the authoritative list', () async {
      final blockRepo = _ControllableBlockRepository();
      addTearDown(blockRepo.dispose);
      final blockInboxCase = buildTestInboxCase(
        repo,
        beaconRoom,
        forwardRepository: forwardRepo,
        realtimeSyncCase: realtimeSyncCase,
        blockCase: BlockCase(blockRepo),
      );
      repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: blockInboxCase,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((state) => state.isSuccess);
      expect(repo.fetchCallCount, 1);
      repo.fetchResult = [_item(status: InboxItemStatus.rejected)];

      blockRepo.emitBlock();
      await cubit.stream.firstWhere(
        (s) => s.items.single.status == InboxItemStatus.rejected,
      );
      expect(cubit.state.pendingMovedNudge, isNull);
      await cubit.close();
    });

    test('overlapping fetches coalesce; latest snapshot wins', () async {
      repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      await cubit.stream.firstWhere((state) => state.isSuccess);
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue(times: 5);

      final first = Completer<List<InboxItem>>();
      final second = Completer<List<InboxItem>>();
      repo.pendingFetches.addAll([first, second]);

      final a = cubit.fetch(showLoading: false, showError: false);
      final b = cubit.fetch(showLoading: false, showError: false);

      first.complete([_item(status: InboxItemStatus.watching)]);
      await pumpEventQueue(times: 30);
      second.complete([_item(status: InboxItemStatus.rejected)]);

      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(cubit.state.items.single.status, InboxItemStatus.rejected);
      await cubit.close();
    });

    test('failed initial fetch sets projectionFailed', () async {
      final initial = Completer<List<InboxItem>>();
      repo.pendingFetches.add(initial);

      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      expect(cubit.state.isLoading, isTrue);
      final failed = cubit.stream.firstWhere((s) => s.projectionFailed);

      await pumpEventQueue(times: 30);
      expect(repo.fetchCallCount, 1);
      scheduleMicrotask(
        () => initial.completeError(Exception('initial fetch failed')),
      );
      await failed;

      expect(cubit.state.projectionLoaded, isFalse);
      expect(cubit.state.projectionFailed, isTrue);
      await cubit.close();
    });

    test('successful fetch clears projectionFailed', () async {
      final initial = Completer<List<InboxItem>>();
      repo.pendingFetches.add(initial);

      final cubit = InboxCubit(
        userId: 'u1',
        inboxCase: case_,
        effects: FakeUiEffectPort(),
      );
      final failed = cubit.stream.firstWhere((s) => s.projectionFailed);

      await pumpEventQueue(times: 30);
      expect(repo.fetchCallCount, 1);
      scheduleMicrotask(
        () => initial.completeError(Exception('initial fetch failed')),
      );
      await failed;
      expect(cubit.state.projectionFailed, isTrue);

      repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
      await cubit.fetch();
      expect(cubit.state.projectionLoaded, isTrue);

      expect(cubit.state.projectionLoaded, isTrue);
      expect(cubit.state.projectionFailed, isFalse);
      await cubit.close();
    });

    test(
      'failure after a prior success does not set projectionFailed',
      () async {
        repo.fetchResult = [_item(status: InboxItemStatus.needsMe)];
        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        await cubit.stream.firstWhere((state) => state.projectionLoaded);
        expect(cubit.state.projectionFailed, isFalse);

        await Future<void>.delayed(BurstCoalescer.window);
        final silent = Completer<List<InboxItem>>();
        repo.pendingFetches.add(silent);
        final fetchDone = cubit.fetch(showLoading: false, showError: false);
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (repo.fetchCallCount < 2 && DateTime.now().isBefore(deadline)) {
          await pumpEventQueue(times: 5);
        }
        expect(repo.fetchCallCount, 2);
        scheduleMicrotask(
          () => silent.completeError(Exception('silent refresh failed')),
        );
        expect(await fetchDone, isFalse);

        expect(cubit.state.projectionLoaded, isTrue);
        expect(cubit.state.projectionFailed, isFalse);
        await cubit.close();
      },
    );

    test(
      'empty initial load is not stuck when a silent refresh fails',
      () async {
        final initial = Completer<List<InboxItem>>();
        final silent = Completer<List<InboxItem>>();
        repo.pendingFetches.addAll([initial, silent]);

        final cubit = InboxCubit(
          userId: 'u1',
          inboxCase: case_,
          effects: FakeUiEffectPort(),
        );
        expect(cubit.state.isLoading, isTrue);
        final settled = cubit.stream.firstWhere(
          (s) => s.isSuccess && s.projectionLoaded,
        );

        realtimePort.emitCatchUp();
        initial.complete(const []);
        await pumpEventQueue(times: 30);
        expect(repo.fetchCallCount, greaterThanOrEqualTo(1));
        // The coalesced burst fetch, however late its window timer fires.
        await eventually(() => repo.fetchCallCount >= 2);
        expect(repo.fetchCallCount, 2);
        scheduleMicrotask(
          () => silent.completeError(Exception('silent refresh failed')),
        );
        await settled.timeout(burstCoalescerSettleTimeout);

        expect(cubit.state.isSuccess, isTrue);
        expect(cubit.state.projectionLoaded, isTrue);
        expect(cubit.state.isLoading, isFalse);
        expect(cubit.state.items, isEmpty);
        await cubit.close();
      },
    );
  });
}

InboxItem _item({
  required InboxItemStatus status,
  int? roomUnreadCount,
}) => InboxItem(
  beaconId: 'b-forward',
  latestForwardAt: DateTime.utc(2026),
  status: status,
  roomHints: roomUnreadCount == null
      ? null
      : InboxRoomCardHints(
          isRoomMember: true,
          roomUnreadCount: roomUnreadCount,
        ),
);

InboxCase buildTestInboxCase(
  InboxRepository repo,
  BeaconThreadsCase beaconRoom, {
  ForwardRepository? forwardRepository,
  RealtimeSyncCase? realtimeSyncCase,
  BookkeepingRefreshSignal? bookkeepingRefreshSignal,
  BlockCase? blockCase,
}) => InboxCase(
  repo,
  beaconRoom,
  forwardRepository ?? _FakeForwardRepository(),
  realtimeSyncCase ?? RealtimeSyncCase(_TestRealtimeSyncPort()),
  bookkeepingRefreshSignal ?? BookkeepingRefreshSignal(),
  blockCase ?? noopBlockCase(),
);

BeaconThreadsCase _buildTestBeaconThreadsCase({
  _FakeBeaconThreadsRepository? roomRepo,
}) => BeaconThreadsCase(
  roomRepo ?? _FakeBeaconThreadsRepository(),
  _FakeFactCardRepository(),
  _FakePollingRepository(),
  _FakeRoomHints(),
  RoomReadWatermarkStore.testing(),
  RealtimeSyncCase(_TestRealtimeSyncPort()),
);

BeaconThreadsCase buildTestBeaconThreadsCase() => _buildTestBeaconThreadsCase();

class _FakeRoomHints implements BeaconRoomHintsRepository {
  @override
  Future<Map<String, InboxRoomCardHints>> fetchByBeaconIds(
    Iterable<String> beaconIds,
  ) async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBeaconThreadsRepository implements BeaconThreadsRepository {
  final _roomInvalidations =
      StreamController<BeaconRoomInvalidation>.broadcast();

  @override
  Stream<String> get beaconRoomRefresh =>
      _roomInvalidations.stream.map((e) => e.beaconId);

  @override
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _roomInvalidations.stream;

  void emitRoomInvalidation(BeaconRoomInvalidation invalidation) {
    _roomInvalidations.add(invalidation);
  }

  @override
  Future<void> dispose() => _roomInvalidations.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFactCardRepository implements BeaconFactCardRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePollingRepository implements PollingRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ControllableBlockRepository implements BlockRepository {
  final _changes = StreamController<RepositoryEvent<BlockIntent>>.broadcast();

  @override
  Stream<RepositoryEvent<BlockIntent>> get changes => _changes.stream;

  void emitBlock({String objectId = 'U-blocked'}) {
    _changes.add(
      RepositoryEventCreate(BlockIntent(blocked: Profile(id: objectId))),
    );
  }

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeInboxRepository implements InboxRepository {
  ({String beaconId, String privateNote})? lastDismiss;
  final _localMutationsController = StreamController<void>.broadcast();

  List<InboxItem> fetchResult = const [];
  String? lastFetchUserId;
  int fetchCallCount = 0;
  final pendingFetches = <Completer<List<InboxItem>>>[];

  ({
    String beaconId,
    InboxItemStatus status,
    String rejectionMessage,
  })?
  lastSetStatus;

  ({
    String beaconId,
    DateTime? dismissedAt,
  })?
  lastDismissTombstone;

  @override
  Stream<void> get localMutations => _localMutationsController.stream;

  void emitLocalMutation() {
    if (!_localMutationsController.isClosed) {
      _localMutationsController.add(null);
    }
  }

  @override
  Future<List<InboxItem>> fetch({required String userId}) async {
    fetchCallCount++;
    lastFetchUserId = userId;
    if (pendingFetches.isNotEmpty) {
      return pendingFetches.removeAt(0).future;
    }
    await Future<void>.delayed(Duration.zero);
    return fetchResult;
  }

  @override
  Future<
    ({
      InboxItemStatus? status,
      InboxProvenance provenance,
      String latestNotePreview,
    })
  >
  fetchInboxContextForBeacon(String beaconId) {
    throw UnimplementedError();
  }

  /// When set, [setStatus] throws it (and records nothing).
  Object? setStatusError;

  @override
  Future<void> setStatus({
    required String beaconId,
    required InboxItemStatus status,
    String rejectionMessage = '',
  }) async {
    final error = setStatusError;
    if (error != null) throw error;
    lastSetStatus = (
      beaconId: beaconId,
      status: status,
      rejectionMessage: rejectionMessage,
    );
  }

  @override
  Future<void> dismiss({
    required String beaconId,
    String privateNote = '',
  }) async {
    lastDismiss = (beaconId: beaconId, privateNote: privateNote);
  }

  @override
  Future<bool> cantHelp({
    required String beaconId,
    String message = '',
  }) async {
    await setStatus(
      beaconId: beaconId,
      status: InboxItemStatus.rejected,
      rejectionMessage: message,
    );
    return true;
  }

  @override
  Future<ForwardRemoval> removeForward({required String beaconId}) {
    throw UnimplementedError();
  }

  @override
  Future<ForwardRemoval> markNotForMe({String? beaconId, String? decisionId}) {
    throw UnimplementedError();
  }

  @override
  Future<ForwardRemoval> undoForwardRemoval({required String decisionId}) {
    throw UnimplementedError();
  }

  final returnedToInbox = <String>[];

  @override
  Future<bool> returnToInbox({required String beaconId}) async {
    returnedToInbox.add(beaconId);
    return true;
  }

  @override
  Future<void> dismissTombstone({
    required String beaconId,
    DateTime? dismissedAt,
  }) async {
    lastDismissTombstone = (
      beaconId: beaconId,
      dismissedAt: dismissedAt,
    );
  }

  List<InboxItem> activityOffersPages = const [];
  int activityOffersPageCalls = 0;
  ({
    DateTime cursorAt,
    String cursorBeaconId,
    int limit,
  })?
  lastActivityOffersPageArgs;

  int openForwardsCount = 0;
  bool failOpenForwardsCount = false;
  int openForwardsCountCalls = 0;

  Map<String, InboxItem> inboxItemsByBeacon = {};

  @override
  Future<({List<InboxItem> page, int totalCount})>
  fetchActivityOffersFirstPage({
    required String userId,
    int limit = 20,
  }) async {
    return (page: activityOffersPages, totalCount: openForwardsCount);
  }

  @override
  Future<List<InboxItem>> fetchActivityOffersPage({
    required String userId,
    required DateTime cursorAt,
    required String cursorBeaconId,
    int limit = 20,
  }) async {
    activityOffersPageCalls++;
    lastActivityOffersPageArgs = (
      cursorAt: cursorAt,
      cursorBeaconId: cursorBeaconId,
      limit: limit,
    );
    return activityOffersPages;
  }

  @override
  Future<int> fetchOpenForwardsCount() async {
    openForwardsCountCalls++;
    if (failOpenForwardsCount) {
      throw StateError('count offline');
    }
    return openForwardsCount;
  }

  @override
  Future<List<InboxItem>> fetchInboxItemsForBeacons({
    required String userId,
    required List<String> beaconIds,
  }) async {
    return [
      for (final id in beaconIds)
        if (inboxItemsByBeacon.containsKey(id))
          inboxItemsByBeacon[id]!
        else
          ...activityOffersPages.where((e) => e.beaconId == id),
    ];
  }

  @override
  Future<void> dispose() async {
    await _localMutationsController.close();
  }
}

class _FakeForwardRepository implements ForwardRepository {
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final _forwardChanges = StreamController<String>.broadcast();
  final _forwardCommandCompleted = StreamController<String>.broadcast();

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<String> get forwardCommandCompleted => _forwardCommandCompleted.stream;

  void emitForwardChange(String beaconId) => _forwardChanges.add(beaconId);

  void emitHelpOfferChange(HelpOfferEvent event) =>
      _helpOfferChanges.add(event);

  void emitForwardCommandCompleted(String beaconId) {
    _forwardChanges.add(beaconId);
    _forwardCommandCompleted.add(beaconId);
  }

  @override
  Future<void> dispose() async {
    await _helpOfferChanges.close();
    await _forwardChanges.close();
    await _forwardCommandCompleted.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _TestRealtimeSyncPort implements RealtimeSyncPort {
  final _catchUps = StreamController<RealtimeCatchUp>.broadcast();
  final _entityChanges = StreamController<RealtimeEntityChange>.broadcast();

  void emitEntityChange(RealtimeEntityChange change) =>
      _entityChanges.add(change);

  void emitCatchUp() {
    _catchUps.add(
      const RealtimeCatchUp(
        accountId: 'u1',
        connectionEpoch: 2,
        reason: RealtimeCatchUpReason.webSocketReconnected,
      ),
    );
  }

  @override
  Stream<RealtimeCatchUp> get catchUps => _catchUps.stream;

  @override
  Stream<RealtimeConnectionStatus> get connectionStatuses =>
      const Stream.empty();

  @override
  Stream<RealtimeEntityChange> get entityChanges => _entityChanges.stream;

  @override
  void requestCatchUp(RealtimeCatchUpReason reason) {}

  @override
  Future<void> dispose() async {
    await _catchUps.close();
    await _entityChanges.close();
  }
}
