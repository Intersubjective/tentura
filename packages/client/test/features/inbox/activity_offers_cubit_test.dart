import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_cubit.dart';

import '../../support/attention_case_factory.dart';
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import 'activity_offers_test_support.dart';
import 'inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import '../../support/noop_attention_actor_profiles.dart';

Future<void> _settle([int turns = 12]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.microtask(() {});
  }
  // Outlasts the cubit's 50 ms desk-relevance debounce with room to spare: a
  // 10 ms margin flaked when the runner was busy.
  await Future<void>.delayed(const Duration(milliseconds: 150));
}

/// Polls [done] instead of trusting a fixed pause: a loaded CI runner can take
/// far longer than any wall-clock margin, a condition wait only costs what the
/// work really takes.
Future<void> _waitFor(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

InboxItem _offer(String beaconId, DateTime at) => InboxItem(
  beaconId: beaconId,
  latestForwardAt: at,
);

final class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _AttentionRepo extends ConfigurableActivityOffersAttentionRepo {
  Set<String> unread = const {};

  @override
  Future<AttentionFeed> fetch({
    required AttentionView view,
    String? cursor,
    String? search,
    int limit = 50,
    AttentionSurface? surface,
  }) async => const AttentionFeed(
    summary: AttentionSummary(),
    page: AttentionFeedPage(),
  );

  @override
  Future<Set<String>> unreadForBeacons(Set<String> beaconIds) async =>
      unread.intersection(beaconIds);

  @override
  Future<Set<String>> liveObligationBeacons() async => const {};

  @override
  Future<int> markAllSeen({AttentionSurface? surface}) async => 0;

  @override
  Future<int> markSeen(List<String> ids) async => 0;

  @override
  Future<int> markUnseen(List<String> ids) async => 0;

  @override
  Future<int> settle({required String receiptId, required String kind}) async =>
      0;
}

final class _ForwardRepo implements ForwardRepository {
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final _forwardChanges = StreamController<String>.broadcast();
  final _forwardCommandCompleted = StreamController<String>.broadcast();

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<String> get forwardCommandCompleted => _forwardCommandCompleted.stream;

  void emitDeskChange(String beaconId) => _forwardChanges.add(beaconId);

  void emitHelpOffer(HelpOfferEvent event) => _helpOfferChanges.add(event);

  @override
  Future<void> dispose() async {
    await _helpOfferChanges.close();
    await _forwardChanges.close();
    await _forwardCommandCompleted.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeInboxRepository repo;
  late _ForwardRepo forwardRepo;
  late InboxCase inboxCase;
  late _AttentionRepo attentionRepo;
  late ActivityOffersCubit cubit;

  ActivityOffersCubit buildCubit({
    FakeInboxRepository? inboxRepo,
    _AttentionRepo? attention,
    int pageSize = 20,
  }) {
    final sync = buildTestRealtimeSync();
    final attentionCase = buildAttentionCase(
      repository: attention ?? attentionRepo,
      accounts: _Accounts(),
      realtimeSyncCase: sync.case_,
      blockCase: noopBlockCase(),
      feedSessions: FeedSessionRegistry(),
      logger: Logger('activity-offers-test'),
    );
    inboxCase = buildTestInboxCase(
      inboxRepo ?? repo,
      buildTestBeaconThreadsCase(),
      forwardRepository: forwardRepo,
      realtimeSyncCase: sync.case_,
    );
    return ActivityOffersCubit(
      userId: 'u1',
      inboxCase: inboxCase,
      attentionCase: attentionCase,
      pageSize: pageSize,
      actorProfiles: buildNoopAttentionActorProfiles(),
    );
  }

  setUp(() {
    repo = FakeInboxRepository();
    forwardRepo = _ForwardRepo();
    attentionRepo = _AttentionRepo();
  });

  tearDown(() async {
    await cubit.close();
    await forwardRepo.dispose();
    await repo.dispose();
  });

  group('paging', () {
    test('loadMore uses V2 nextCursor not item latestForwardAt', () async {
      const opaqueCursor = 'v2-cursor-not-latest-forward-at';
      final at = DateTime.utc(2026, 3, 1, 12);
      final first = [
        _offer('B3', at),
        _offer('B2', at),
      ];
      final second = [
        _offer('B1', at),
        _offer('B0', at.subtract(const Duration(hours: 1))),
      ];
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: [...first, ...second],
        nextCursor: opaqueCursor,
        totalCount: 4,
      );
      attentionRepo.offerRows = [
        for (final item in first) activityOfferSortRow(item),
      ];
      attentionRepo.secondOfferRows = [
        for (final item in second) activityOfferSortRow(item),
      ];
      attentionRepo.secondOffersNextCursor = null;
      cubit = buildCubit(pageSize: 2);

      await cubit.loadFirst();
      expect(cubit.state.offersNextCursor, opaqueCursor);
      final reordered = [
        cubit.state.items.last,
        ...cubit.state.items.sublist(0, cubit.state.items.length - 1),
      ];
      cubit.emit(cubit.state.copyWith(items: reordered));

      await cubit.loadMore();
      expect(attentionRepo.lastActivityOffersCursor, opaqueCursor);
      expect(
        attentionRepo.lastActivityOffersCursor,
        isNot(cubit.state.items.last.latestForwardAt.toIso8601String()),
      );
      expect(
        cubit.state.items.map((e) => e.beaconId).toSet(),
        {'B3', 'B2', 'B1', 'B0'},
      );
      expect(cubit.state.hasMore, isFalse);
    });
  });

  group('live arrival', () {
    test('inserts at top when not scrolled away', () {
      fakeAsync((time) {
        final first = [_offer('B1', DateTime.utc(2026))];
        wireActivityOffersV2(
          inbox: repo,
          attention: attentionRepo,
          items: first,
        );
        repo.openForwardsCount = 1;
        cubit = buildCubit();

        unawaited(cubit.loadFirst());
        time.flushMicrotasks();
        expect(cubit.state.items.map((e) => e.beaconId), ['B1']);
        final arrival = _offer('B-new', DateTime.utc(2026, 6));
        attentionRepo.offerRows = [
          ...attentionRepo.offerRows,
          activityOfferSortRow(arrival),
        ];
        repo.inboxItemsByBeacon[arrival.beaconId] = arrival;

        forwardRepo.emitDeskChange('B-new');
        // Deliver the desk change, then run the cubit's 50 ms debounce.
        time.elapse(const Duration(milliseconds: 50));

        expect(cubit.state.items.first.beaconId, 'B-new');
        expect(cubit.state.heldBackIds, isEmpty);
      });
    });

    test('held back while scrolled away until revealHeldBack', () {
      fakeAsync((time) {
        final first = [_offer('B1', DateTime.utc(2026))];
        wireActivityOffersV2(
          inbox: repo,
          attention: attentionRepo,
          items: first,
        );
        repo.openForwardsCount = 1;
        cubit = buildCubit();

        unawaited(cubit.loadFirst());
        time.flushMicrotasks();
        expect(cubit.state.items.map((e) => e.beaconId), ['B1']);
        cubit.setScrolledAway(true);
        final arrival = _offer('B-new', DateTime.utc(2026, 6));
        attentionRepo.offerRows = [
          ...attentionRepo.offerRows,
          activityOfferSortRow(arrival),
        ];
        repo.inboxItemsByBeacon[arrival.beaconId] = arrival;

        forwardRepo.emitDeskChange('B-new');
        // Deliver the desk change, then run the cubit's 50 ms debounce.
        time.elapse(const Duration(milliseconds: 50));

        expect(cubit.state.items.map((e) => e.beaconId), ['B1']);
        expect(cubit.state.heldBackIds, {'B-new'});

        cubit.revealHeldBack();
        expect(cubit.state.items.first.beaconId, 'B-new');
        expect(cubit.state.heldBackIds, isEmpty);
        time.flushMicrotasks();
      });
    });
  });

  group('demotion', () {
    test('watch removes row and emits demotedBeaconIds', () async {
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: [_offer('B1', DateTime.utc(2026))],
      );
      repo.openForwardsCount = 1;
      cubit = buildCubit();

      await cubit.loadFirst();
      final demoted = <String>[];
      final demotionObserved = Completer<void>();
      final sub = cubit.demotedBeaconIds.listen((beaconId) {
        demoted.add(beaconId);
        if (!demotionObserved.isCompleted) demotionObserved.complete();
      });
      addTearDown(sub.cancel);
      final rowRemoved = cubit.stream.firstWhere(
        (state) => state.items.isEmpty && state.totalCount == 0,
      );

      attentionRepo.offerRows = attentionRepo.offerRows
          .where((row) => row.beaconId != 'B1')
          .toList();
      forwardRepo.emitDeskChange('B1');
      await Future.wait([
        rowRemoved,
        demotionObserved.future,
      ]).timeout(const Duration(seconds: 5));

      expect(cubit.state.items, isEmpty);
      expect(cubit.state.totalCount, 0);
      expect(demoted, ['B1']);
    });

    test('reject demotes via help-offer stream', () async {
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: [_offer('B2', DateTime.utc(2026))],
      );
      repo.openForwardsCount = 1;
      cubit = buildCubit();

      await cubit.loadFirst();
      final demoted = <String>[];
      final sub = cubit.demotedBeaconIds.listen(demoted.add);

      attentionRepo.offerRows = attentionRepo.offerRows
          .where((row) => row.beaconId != 'B2')
          .toList();
      forwardRepo.emitHelpOffer(const HelpOfferCreated('B2'));
      await _settle(20);
      await _waitFor(() => cubit.state.items.isEmpty && demoted.isNotEmpty);

      expect(cubit.state.items, isEmpty);
      expect(demoted, ['B2']);
      await sub.cancel();
    });

    test('restored rejected re-upserts through open-forward refetch', () async {
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: [_offer('B3', DateTime.utc(2026))],
      );
      repo.openForwardsCount = 1;
      cubit = buildCubit();

      await cubit.loadFirst();
      attentionRepo.offerRows = attentionRepo.offerRows
          .where((row) => row.beaconId != 'B3')
          .toList();
      forwardRepo.emitDeskChange('B3');
      await _waitFor(() => cubit.state.items.isEmpty);
      expect(cubit.state.items, isEmpty);

      final restored = _offer('B3', DateTime.utc(2026, 7));
      attentionRepo.offerRows = [
        activityOfferSortRow(restored),
      ];
      repo.inboxItemsByBeacon['B3'] = restored;
      forwardRepo.emitDeskChange('B3');
      await _waitFor(
        () =>
            cubit.state.items.length == 1 &&
            cubit.state.items.single.latestForwardAt ==
                restored.latestForwardAt,
      );

      expect(cubit.state.items.single.beaconId, 'B3');
      expect(
        cubit.state.items.single.latestForwardAt,
        restored.latestForwardAt,
      );
    });
  });

  group('live refresh eligibility (#928)', () {
    test('does not pin a Post when the v2 row is absent', () async {
      const postId = 'B-post-parent';
      wireActivityOffersV2(inbox: repo, attention: attentionRepo, items: []);
      attentionRepo.v2AbsentBeaconIds = {postId};
      repo.inboxItemsByBeacon[postId] = InboxItem(
        beaconId: postId,
        latestForwardAt: DateTime.utc(2026, 10, 24),
        beacon: Beacon(
          id: postId,
          kind: BeaconKind.post,
          author: const Profile(id: 'a', displayName: 'Alice'),
          createdAt: DateTime.utc(2026, 10, 24),
          updatedAt: DateTime.utc(2026, 10, 24),
        ),
      );
      cubit = buildCubit();
      await cubit.loadFirst();

      forwardRepo.emitDeskChange(postId);
      await _settle(20);

      expect(cubit.state.items, isEmpty);
      expect(attentionRepo.beaconOfferLookups, contains(postId));
    });
  });

  group('totalCount', () {
    test('reflects aggregate before all pages are loaded', () async {
      final at = DateTime.utc(2026, 3);
      final first = [_offer('B2', at), _offer('B1', at)];
      final second = [_offer('B0', at.subtract(const Duration(hours: 1)))];
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: first,
        nextCursor: 'more',
        totalCount: 3,
      );
      attentionRepo.secondOfferRows = [
        for (final item in second) activityOfferSortRow(item),
      ];
      cubit = buildCubit(pageSize: 2);

      await cubit.loadFirst();
      expect(cubit.state.items.length, 2);
      expect(cubit.state.totalCount, 3);
    });

    test('failed offers fetch leaves count from prior success', () async {
      wireActivityOffersV2(
        inbox: repo,
        attention: attentionRepo,
        items: [_offer('B1', DateTime.utc(2026))],
        nextCursor: 'more',
      );
      cubit = buildCubit();

      await cubit.loadFirst();
      expect(cubit.state.totalCount, 1);

      attentionRepo.failActivityOffers = true;
      await cubit.loadMore();
      expect(cubit.state.pageLoadFailed, isTrue);
      expect(cubit.state.totalCount, 1);
    });
  });
}
