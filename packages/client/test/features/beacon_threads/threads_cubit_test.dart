import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';

import '../../support/test_realtime_sync.dart';

const _kBeaconId = 'b-threads-test';
const _kMyUserId = 'me-threads';
const _kOtherUserId = 'other-user';
final _kSeenAt = DateTime.utc(2026, 8, 14, 10);
final _kReadThrough = DateTime.utc(2026, 8, 14, 12);

class _MockProfileCubit extends Mock implements ProfileCubit {
  _MockProfileCubit(String userId) : _userId = userId;
  final String _userId;

  @override
  ProfileState get state => ProfileState(
    profile: Profile(id: _userId, displayName: 'T'),
  );

  @override
  Stream<ProfileState> get stream => Stream.value(state);
}

class _FakeBeaconFactCardRepository extends Fake
    implements BeaconFactCardRepository {
  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) async => [];
}

class _FakeBeaconRoomHintsRepository extends Fake
    implements BeaconRoomHintsRepository {}

class _FakePollingRepository extends Fake implements PollingRepository {}

class _FakeBeaconThreadsRepository extends Fake
    implements BeaconThreadsRepository {
  List<RequestThread> threads = const [];
  int listThreadsCallCount = 0;
  Object? listThreadsError;
  Completer<void>? listThreadsGate;

  final _invalidations = StreamController<BeaconRoomInvalidation>.broadcast();

  @override
  Stream<String> get beaconRoomRefresh => const Stream.empty();

  @override
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _invalidations.stream;

  void emitInvalidation(BeaconRoomEntityType entityType) {
    _invalidations.add(
      BeaconRoomInvalidation(
        beaconId: _kBeaconId,
        entityType: entityType,
      ),
    );
  }

  @override
  Future<List<RequestThread>> fetchThreads(String beaconId) async {
    listThreadsCallCount++;
    final gate = listThreadsGate;
    if (gate != null) {
      listThreadsGate = null;
      await gate.future;
    }
    final error = listThreadsError;
    if (error != null) {
      if (error is Exception) throw error;
      if (error is Error) throw error;
      throw StateError(error.toString());
    }
    return threads;
  }

  @override
  Future<void> dispose() => _invalidations.close();

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) async => const [];

  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) async =>
      const [];

  @override
  Future<BeaconRoomState> fetchBeaconRoomState(String beaconId) async =>
      BeaconRoomState(beaconId: beaconId, updatedAt: DateTime.utc(2026));

  @override
  Future<String> createMessage({
    required String beaconId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    RoomPendingUpload? firstAttachment,
    List<String> explicitMentionUserIds = const [],
    List<int> explicitMentionOffsets = const [],
    List<int> explicitMentionLengths = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    String? clientMessageId,
  }) async => 'msg-created';
}

CoordinationItem _item({
  required String id,
  CoordinationItemKind kind = CoordinationItemKind.ask,
  CoordinationItemStatus status = CoordinationItemStatus.open,
  bool published = true,
  String creatorId = _kMyUserId,
  String? targetPersonId = _kOtherUserId,
  int unreadCount = 0,
}) => CoordinationItem(
  id: id,
  beaconId: _kBeaconId,
  kind: kind,
  status: status,
  creatorId: creatorId,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 2),
  published: published,
  targetPersonId: targetPersonId,
  unreadCount: unreadCount,
);

RequestThreadKind _threadKindFor(CoordinationItemKind kind) => switch (kind) {
  CoordinationItemKind.ask => RequestThreadKind.ask,
  CoordinationItemKind.promise => RequestThreadKind.promise,
  CoordinationItemKind.blocker => RequestThreadKind.blocker,
  CoordinationItemKind.plan => RequestThreadKind.ask,
};

RequestThread _generalThread({
  int unreadCount = 0,
  DateTime? lastSeenAt,
}) => RequestThread(
  threadId: RequestThread.generalId,
  kind: RequestThreadKind.general,
  unreadCount: unreadCount,
  lastSeenAt: lastSeenAt ?? _kSeenAt,
);

RequestThread _semanticThread({
  required CoordinationItem item,
  int unreadCount = 0,
  DateTime? lastSeenAt,
}) => RequestThread(
  threadId: item.id,
  kind: _threadKindFor(item.kind),
  unreadCount: unreadCount,
  lastSeenAt: lastSeenAt ?? _kSeenAt,
  item: item,
);

BeaconThreadsCase _makeCase(
  _FakeBeaconThreadsRepository repo, {
  RoomReadWatermarkStore? watermark,
}) => BeaconThreadsCase(
  repo,
  _FakeBeaconFactCardRepository(),
  _FakePollingRepository(),
  _FakeBeaconRoomHintsRepository(),
  watermark ?? RoomReadWatermarkStore.testing(),
  buildTestRealtimeSync().case_,
);

void _registerProfileCubit(String userId) {
  final getIt = GetIt.instance;
  if (getIt.isRegistered<ProfileCubit>()) {
    // ignore: discarded_futures
    getIt.unregister<ProfileCubit>();
  }
  getIt.registerSingleton<ProfileCubit>(_MockProfileCubit(userId));
  addTearDown(() {
    if (getIt.isRegistered<ProfileCubit>()) {
      // ignore: discarded_futures
      getIt.unregister<ProfileCubit>();
    }
  });
}

ThreadsCubit _cubit({
  required _FakeBeaconThreadsRepository repo,
  RoomReadWatermarkStore? watermark,
}) => ThreadsCubit(
  beaconId: _kBeaconId,
  beaconThreadsCase: _makeCase(
    repo,
    watermark: watermark,
  ),
);

Future<void> _awaitListThreadsCount(
  _FakeBeaconThreadsRepository repo,
  int expected,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (DateTime.now().isBefore(deadline)) {
    if (repo.listThreadsCallCount >= expected) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(
    'Expected at least $expected listThreads calls, got ${repo.listThreadsCallCount}.',
  );
}

/// Fake time that covers ThreadsCubit's 50 ms invalidation debounce many
/// times over: a refetch scheduled by mistake runs within it.
const _pastRefetchDebounce = Duration(milliseconds: 500);

// tentura-n59 landing gate acceptance (chat read receipts)

void main() {
  setUp(() => _registerProfileCubit(_kMyUserId));

  group('ThreadsCubit fetch', () {
    test('loads threads and resolves unread counts', () async {
      final repo = _FakeBeaconThreadsRepository()
        ..threads = [
          _generalThread(unreadCount: 2),
          _semanticThread(
            item: _item(id: 'ask-1', unreadCount: 3),
            unreadCount: 3,
          ),
        ];
      final cubit = _cubit(repo: repo);
      addTearDown(cubit.close);

      await cubit.fetch();
      final state = cubit.state;

      expect(state.threads, hasLength(2));
      expect(state.resolvedUnreadFor(state.general!), 2);
      expect(state.threadsTabUnreadCount, 2);
      expect(repo.listThreadsCallCount, 1);
    });
  });

  group('ThreadsCubit general-only badge', () {
    test('tab total counts General unread only', () async {
      final activeItem = _item(id: 'active', unreadCount: 4);
      final closedItem = _item(
        id: 'closed',
        status: CoordinationItemStatus.resolved,
        unreadCount: 7,
      );
      final repo = _FakeBeaconThreadsRepository()
        ..threads = [
          _generalThread(unreadCount: 1),
          _semanticThread(item: activeItem, unreadCount: 4),
          _semanticThread(item: closedItem, unreadCount: 7),
        ];
      final cubit = _cubit(repo: repo);
      addTearDown(cubit.close);

      await cubit.fetch();

      expect(cubit.state.threadsTabUnreadCount, 1);
      expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 1);
    });
  });

  group('ThreadsCubit latest-wins fetch', () {
    test(
      'discards stale success when a newer generation completes first',
      () async {
        final repo = _FakeBeaconThreadsRepository();
        final cubit = _cubit(repo: repo);
        addTearDown(cubit.close);

        final slowGate = Completer<void>();
        repo.listThreadsGate = slowGate;
        repo.threads = [_generalThread(unreadCount: 99)];

        final slow = cubit.fetch();
        await Future<void>.delayed(const Duration(milliseconds: 5));

        repo.listThreadsGate = null;
        repo.threads = [_generalThread(unreadCount: 1)];
        await cubit.fetch();
        expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 1);

        slowGate.complete();
        await slow;
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 1);
        expect(repo.listThreadsCallCount, 2);
      },
    );

    test(
      'discards stale error when a newer generation already succeeded',
      () async {
        final repo = _FakeBeaconThreadsRepository();
        final cubit = _cubit(repo: repo);
        addTearDown(cubit.close);

        final slowGate = Completer<void>();
        repo.listThreadsGate = slowGate;
        repo.listThreadsError = StateError('stale failure');
        repo.threads = [_generalThread()];

        final slow = cubit.fetch();
        await Future<void>.delayed(const Duration(milliseconds: 5));

        repo.listThreadsError = null;
        repo.listThreadsGate = null;
        repo.threads = [_generalThread(unreadCount: 2)];
        await cubit.fetch();
        expect(cubit.state.loadError, isNull);
        expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 2);

        slowGate.complete();
        await slow;
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(cubit.state.loadError, isNull);
        expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 2);
      },
    );
  });

  group('ThreadsCubit close during fetch', () {
    test('success completing after close does not emit or throw', () async {
      final repo = _FakeBeaconThreadsRepository()..threads = [_generalThread()];
      final cubit = _cubit(repo: repo);

      final gate = Completer<void>();
      repo.listThreadsGate = gate;
      final inFlight = cubit.fetch();
      await Future<void>.delayed(const Duration(milliseconds: 5));

      await cubit.close();
      gate.complete();
      await expectLater(inFlight, completes);
      expect(cubit.state.threads, isEmpty);
    });

    test('error completing after close does not emit or throw', () async {
      final repo = _FakeBeaconThreadsRepository()
        ..listThreadsError = StateError('late failure');
      final cubit = _cubit(repo: repo);

      final gate = Completer<void>();
      repo.listThreadsGate = gate;
      final inFlight = cubit.fetch();
      await Future<void>.delayed(const Duration(milliseconds: 5));

      await cubit.close();
      gate.complete();
      await expectLater(inFlight, completes);
      expect(cubit.state.loadError, isNull);
    });
  });

  group('ThreadsCubit invalidation', () {
    test('coalesces bursty non-seen invalidations into one fetch', () async {
      final repo = _FakeBeaconThreadsRepository()..threads = [_generalThread()];
      final cubit = _cubit(repo: repo);
      addTearDown(cubit.close);

      await cubit.fetch();
      expect(repo.listThreadsCallCount, 1);

      repo.emitInvalidation(BeaconRoomEntityType.roomMessage);
      repo.emitInvalidation(BeaconRoomEntityType.coordinationItem);
      repo.emitInvalidation(BeaconRoomEntityType.participant);

      await _awaitListThreadsCount(repo, 2);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(repo.listThreadsCallCount, 2);
    });

    test('a read cursor clears unread without refetching threads', () {
      fakeAsync((async) {
        final watermark = RoomReadWatermarkStore.testing();
        final repo = _FakeBeaconThreadsRepository()
          ..threads = [_generalThread(unreadCount: 1)];
        final cubit = _cubit(repo: repo, watermark: watermark);

        unawaited(cubit.fetch());
        async.flushMicrotasks();
        expect(repo.listThreadsCallCount, 1);

        watermark.observeServerCursor(_kBeaconId, DateTime.utc(2030));
        // Fake time, well past the 50 ms debounced refetch: a refetch
        // scheduled by the cursor would have run by now.
        async.elapse(_pastRefetchDebounce);

        expect(
          cubit.state.resolvedUnreadByThreadId[RequestThread.generalId],
          0,
        );
        expect(repo.listThreadsCallCount, 1);
        unawaited(cubit.close());
        async.flushMicrotasks();
      });
    });

    test('roomSeenPeer invalidation does not refetch threads', () async {
      final repo = _FakeBeaconThreadsRepository()..threads = [_generalThread()];
      final cubit = _cubit(repo: repo);
      addTearDown(cubit.close);

      await cubit.fetch();
      expect(repo.listThreadsCallCount, 1);

      repo.emitInvalidation(BeaconRoomEntityType.roomSeenPeer);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(
        repo.listThreadsCallCount,
        1,
        reason:
            'peer read-presence must stay out of the threads refetch allow-list',
      );
    });

    test('invalidation filter documents roomSeenPeer exclusion', () {
      final source = File(
        'lib/features/beacon_threads/ui/bloc/threads_cubit.dart',
      ).readAsStringSync();

      expect(
        source,
        contains('roomSeenPeer'),
        reason:
            'threads refetch allow-list must call out roomSeenPeer as '
            'presence-only and excluded beside roomSeen',
      );
    });
  });

  group('ThreadsCubit watermark changes', () {
    test(
      'optimistically suppresses unread without a network refetch',
      () => fakeAsync((async) {
        final watermark = RoomReadWatermarkStore.testing();
        final repo = _FakeBeaconThreadsRepository()
          ..threads = [
            _generalThread(unreadCount: 3, lastSeenAt: _kSeenAt),
            _semanticThread(
              item: _item(id: 'ask-1'),
              unreadCount: 2,
              lastSeenAt: _kSeenAt,
            ),
          ];
        final case_ = _makeCase(repo, watermark: watermark);
        final cubit = ThreadsCubit(
          beaconId: _kBeaconId,
          beaconThreadsCase: case_,
        );

        unawaited(cubit.fetch());
        async.flushMicrotasks();
        expect(cubit.state.threadsTabUnreadCount, 3);

        case_.observeReadThrough(
          _kBeaconId,
          _kReadThrough,
          threadId: RequestThread.generalId,
        );
        // Fake time past the debounced refetch window (see above).
        async.elapse(_pastRefetchDebounce);

        expect(repo.listThreadsCallCount, 1);
        expect(cubit.state.resolvedUnreadFor(cubit.state.general!), 0);
        expect(cubit.state.threadsTabUnreadCount, 0);
        unawaited(cubit.close());
        async.flushMicrotasks();
      }),
    );
  });
}
