import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/attention_ack_store.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';

import '../../support/attention_case_factory.dart';
import '../../support/test_realtime_sync.dart';
import '../../features/block/support/controllable_block_case.dart';
import 'attention_case_test_support.dart';

const _feedDest = attentionCaseTestFeedDest;

AttentionFeedSession _feedSession(AttentionCase attention) =>
    attentionCaseTestFeedSession(attention);

typedef _Accounts = AttentionCaseTestAccounts;
typedef _Repository = AttentionCaseTestRepository;

AttentionFeed _feed({int unread = 1, List<AttentionReceipt>? items}) =>
    attentionCaseTestFeed(unread: unread, items: items);

AttentionReceipt _receipt({String id = 'receipt-1'}) =>
    attentionCaseTestReceipt(id: id);

AttentionReceipt _seenReceipt({String id = 'receipt-1'}) =>
    attentionCaseTestSeenReceipt(id: id);

Future<void> _settle() => attentionCaseTestSettle();

void main() {
  test('ack store overlays unseen until that generation confirms', () {
    final store = AttentionAckStore()..resetForAccount('account-a');
    final seen = _seenReceipt();
    final token = store.markUnseen([seen.id]);
    expect(store.apply(seen).isSeen, isFalse);
    store.markCommitted([seen.id], token);
    expect(store.apply(_receipt()).isSeen, isFalse);
    expect(store.apply(_seenReceipt()).isSeen, isTrue);
  });

  test(
    'ack store stale unseen fetch does not confirm an uncommitted overlay',
    () {
      final store = AttentionAckStore()
        ..resetForAccount('account-a')
        ..markUnseen(['receipt-1']);
      expect(store.apply(_receipt()).isSeen, isFalse);
      expect(store.isOptimisticallyUnseen('receipt-1'), isTrue);
    },
  );

  test('ack store resets optimistic state on account changes', () {
    final store = AttentionAckStore()
      ..resetForAccount('account-a')
      ..markSeen(['receipt-1']);
    expect(store.apply(_receipt()).isSeen, isTrue);

    store.resetForAccount('account-b');
    expect(store.apply(_receipt()).isSeen, isFalse);
  });

  group('AttentionCase', () {
    late _Repository repository;
    late _Accounts accounts;
    late TestRealtimeSyncPort realtimePort;
    late RealtimeSyncCase realtimeCase;
    late FeedSessionRegistry feedSessions;
    late AttentionCase attention;

    setUp(() {
      repository = _Repository();
      accounts = _Accounts();
      feedSessions = FeedSessionRegistry();
      final realtime = buildTestRealtimeSync();
      realtimePort = realtime.port;
      realtimeCase = realtime.case_;
      attention = buildAttentionCase(
        repository: repository,
        accounts: accounts,
        realtimeSyncCase: realtimeCase,
        blockCase: noopBlockCase(),
        feedSessions: feedSessions,
        logger: Logger('attention-case-test'),
      );
      attention.attachFeedSession(_feedDest);
    });

    // R10 — `is_active_attention` is not one expression. The stream union
    // gives each item kind its own, and a synthetic `requestActivity` row's
    // is `stats.event_unseen_count > 0` — nothing to do with its own
    // `requires_action`/`cleared_at`, which the server hardcodes to
    // false/NULL. U15R-c replaced a read-based filter with the *receipt*
    // rule applied to every kind, so a group card whose last optional child
    // was cleared kept its place on a list the server had already dropped it
    // from, displaying `0`.
    test(
      'a grouped row leaves the unread view when its last child is cleared',
      () async {
        final initial = Completer<AttentionFeed>();
        final unreadPage = Completer<AttentionFeed>();
        repository.pendingFetches.addAll([initial, unreadPage]);
        accounts.emit('account-a');
        await _settle();
        final grouped = _receipt(id: 'group-1').copyWith(
          itemKind: AttentionItemKind.requestActivity,
          beaconId: 'beacon-1',
          eventTotal: 1,
          eventUnseenCount: 1,
          eventsPreview: [_receipt(id: 'child-1')],
        );
        initial.complete(_feed(unread: 1, items: [grouped]));
        await _settle();
        attention.setActiveView(_feedDest, AttentionView.unread);
        await _settle();
        unreadPage.complete(_feed(unread: 1, items: [grouped]));
        await _settle();

        repository.clearSnapshots.add(
          const AttentionClearSnapshot(
            snapshotToken: 'tok',
            receiptIds: ['child-1'],
          ),
        );
        final cleared = Completer<AttentionClearResult>();
        repository.pendingClears.add(cleared);
        unawaited(attention.clearReceipt(receiptId: 'child-1'));
        await _settle();
        cleared.complete(
          const AttentionClearResult(
            operationId: 'op',
            status: AttentionOperationStatus.complete,
            appliedReceiptIds: ['child-1'],
          ),
        );
        await _settle();

        expect(
          _feedSession(attention).pages[AttentionView.unread]!.items.map(
            (receipt) => receipt.id,
          ),
          isNot(contains('group-1')),
          reason:
              'the server returns a requestActivity row only while '
              'event_unseen_count > 0; with its one child cleared the client '
              'must not keep showing a card the server has dropped',
        );
      },
    );

    tearDown(() async {
      await attention.dispose();
      await accounts.dispose();
      await realtimePort.dispose();
    });

    test(
      'forwards semantic unread Beacon queries without surface labels',
      () async {
        repository.unreadBeaconIds = {'B1', 'B3'};

        expect(await attention.unreadForBeacons({'B1', 'B2'}), {'B1'});
        expect(repository.markerQueries, [
          {'B1', 'B2'},
        ]);
      },
    );

    test(
      'coalesces notification hints to one in-flight refresh and one rerun',
      () async {
        // CHANGES IN U15R-d: `notification` is routed through the coordinated
        // cross-surface transition (R5, D14) instead of the debounced head
        // refresher, so the burst costs one *transition* fetch rather than
        // joining the one already in flight. The property the test is named
        // for is unchanged and is what the counts below still pin: twenty
        // hints produce one in-flight refresh and one rerun, never twenty.
        final first = Completer<AttentionFeed>();
        final transition = Completer<AttentionFeed>();
        final rerun = Completer<AttentionFeed>();
        repository.pendingFetches.addAll([first, transition, rerun]);
        accounts.emit('account-a');
        await _settle();
        expect(repository.fetchCalls, 1);

        for (var index = 0; index < 20; index++) {
          realtimePort.emitChange(
            const RealtimeEntityChange(
              kind: RealtimeEntityKind.notification,
              aggregateId: 'account-a',
              childId: 'beacon-1',
              operation: RealtimeOperation.insert,
              source: RealtimeChangeSource.serverInvalidation,
            ),
          );
        }
        await _settle();
        expect(
          repository.fetchCalls,
          2,
          reason: 'twenty hints, one transition in flight',
        );

        first.complete(_feed());
        transition.complete(_feed());
        await _settle();
        expect(
          repository.fetchCalls,
          3,
          reason: 'and exactly one rerun for everything that queued behind it',
        );

        rerun.complete(_feed());
        await _settle();
        expect(repository.fetchCalls, 3);
      },
    );

    test('catch-up refreshes the feed head', () async {
      final first = Completer<AttentionFeed>();
      final second = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([first, second]);
      accounts.emit('account-a');
      await _settle();
      first.complete(_feed());
      await _settle();

      realtimePort.emitCatchUp();
      await _settle();
      expect(repository.fetchCalls, 2);
      second.complete(_feed(unread: 2));
      await _settle();
      expect(_feedSession(attention).summary.unreadTotal, 2);
      expect(
        attention.snapshot.summary,
        const AttentionSummary(),
        reason: 'a scoped page cannot supply the account-wide total',
      );
    });

    test('catch-up keeps one UI receipt for each stable receipt id', () async {
      final initial = Completer<AttentionFeed>();
      final reconnect = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([initial, reconnect]);
      accounts.emit('account-a');
      await _settle();
      initial.complete(_feed(items: [_receipt(id: 'existing')]));
      await _settle();

      realtimePort.emitCatchUp();
      await _settle();
      reconnect.complete(
        _feed(
          unread: 2,
          items: [
            _receipt(id: 'new-after-reconnect'),
            _receipt(id: 'existing'),
            _receipt(id: 'existing'),
          ],
        ),
      );
      await _settle();

      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.map(
          (item) => item.id,
        ),
        ['new-after-reconnect', 'existing'],
      );
    });

    test('records QA head refresh latency for the newest receipt', () async {
      final qaRepository = _Repository();
      final qaAccounts = _Accounts();
      final first = Completer<AttentionFeed>();
      final second = Completer<AttentionFeed>();
      qaRepository.pendingFetches.addAll([first, second]);
      final qaSessions = FeedSessionRegistry();
      final qaAttention = buildAttentionCase(
        repository: qaRepository,
        accounts: qaAccounts,
        realtimeSyncCase: realtimeCase,
        blockCase: noopBlockCase(),
        feedSessions: qaSessions,
        logger: Logger('attention-case-qa-latency-test'),
        qaLatencyMeasurementEnabled: true,
      );
      qaAttention.attachFeedSession(_feedDest);
      addTearDown(qaAttention.dispose);
      addTearDown(qaAccounts.dispose);
      final samples = <AttentionHeadRefreshLatency>[];
      final sub = qaAttention.qaHeadRefreshLatencies!.listen(samples.add);

      qaAccounts.emit('account-a');
      await _settle();
      expect(qaRepository.fetchCalls, 1);
      final newerCreatedAt = DateTime.now().toUtc().subtract(
        const Duration(seconds: 5),
      );
      final beforeEmission = DateTime.now().toUtc();
      first.complete(
        _feed(
          items: [
            _receipt(id: 'older').copyWith(
              createdAt: DateTime.now().toUtc().subtract(
                const Duration(seconds: 30),
              ),
            ),
            _receipt(id: 'newer').copyWith(createdAt: newerCreatedAt),
          ],
        ),
      );
      await _settle();
      final afterEmission = DateTime.now().toUtc();

      // Exact, not a wall-clock window: the sample measures the newest
      // receipt, from its createdAt to the emission time it records, and
      // that time is read during the emission (same clock, bracketed).
      expect(samples, hasLength(1));
      final sample = samples.single;
      expect(sample.measuredAt.isBefore(beforeEmission), isFalse);
      expect(sample.measuredAt.isAfter(afterEmission), isFalse);
      expect(sample.receiptCreatedAt, newerCreatedAt);
      expect(sample.latency, sample.measuredAt.difference(newerCreatedAt));
      expect(sample.latency, greaterThanOrEqualTo(const Duration(seconds: 5)));
      expect(qaAttention.lastQaHeadRefreshLatency, samples.single);

      await sub.cancel();
    });

    test('block change refreshes the feed head', () async {
      final blockRepository = _Repository();
      final blockAccounts = _Accounts();
      final blockCase = ControllableBlockCase();
      final blockSessions = FeedSessionRegistry();
      final blockAttention = buildAttentionCase(
        repository: blockRepository,
        accounts: blockAccounts,
        realtimeSyncCase: realtimeCase,
        blockCase: blockCase,
        feedSessions: blockSessions,
        logger: Logger('attention-case-block-test'),
      );
      blockAttention.attachFeedSession(_feedDest);
      addTearDown(blockAttention.dispose);
      addTearDown(blockAccounts.dispose);
      addTearDown(blockCase.dispose);

      final first = Completer<AttentionFeed>();
      final second = Completer<AttentionFeed>();
      blockRepository.pendingFetches.addAll([first, second]);
      blockAccounts.emit('account-a');
      await _settle();
      expect(blockRepository.fetchCalls, 1);

      blockCase.emitBlock();
      await _settle();
      expect(blockRepository.fetchCalls, 1);

      first.complete(_feed());
      await _settle();
      expect(blockRepository.fetchCalls, 2);

      second.complete(_feed());
      await _settle();
      expect(blockRepository.fetchCalls, 2);
    });

    test('account changes reset state and drop stale responses', () async {
      final stale = Completer<AttentionFeed>();
      final fresh = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([stale, fresh]);
      accounts.emit('account-a');
      await _settle();
      accounts.emit('account-b');
      await _settle();
      expect(_feedSession(attention).pages, isEmpty);

      stale.complete(_feed(items: [_receipt(id: 'from-a')]));
      await _settle();
      expect(repository.fetchCalls, 2);
      fresh.complete(_feed(items: [_receipt(id: 'from-b')]));
      await _settle();
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.id,
        'from-b',
      );
    });

    test(
      'optimistic acknowledgements survive stale feed reconciliation',
      () async {
        final initial = Completer<AttentionFeed>();
        final refresh = Completer<AttentionFeed>();
        final mark = Completer<int>();
        repository.pendingFetches.addAll([initial, refresh]);
        repository.pendingMarkSeen.add(mark);
        accounts.emit('account-a');
        await _settle();
        initial.complete(_feed());
        await _settle();

        final command = attention.markSeen(['receipt-1']);
        await _settle();
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isTrue,
        );
        // CHANGES IN U15R-c: was `0`. `unreadTotal` is the server's
        // active-attention count, not a read count — a read leaves it alone
        // (R2/D02).
        expect(_feedSession(attention).summary.unreadTotal, 1);

        mark.complete(1);
        await command;
        await _settle();
        refresh.complete(_feed());
        await _settle();
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isTrue,
        );
      },
    );

    // CHANGES IN U15R-c (was: "optimistic mark-seen decrements server unread
    // not cached length"). It decrements nothing: both the total and the
    // `unread` view are defined server-side by active attention, so reading
    // moves neither. What a read still does is flip the row's read state.
    test(
      'optimistic mark-seen leaves the active-attention total and view alone',
      () async {
        final initial = Completer<AttentionFeed>();
        final unreadPage = Completer<AttentionFeed>();
        repository.pendingFetches.addAll([initial, unreadPage]);
        accounts.emit('account-a');
        await _settle();
        final cached = [
          for (var i = 0; i < 50; i++) _receipt(id: 'r$i'),
        ];
        initial.complete(_feed(unread: 100, items: cached));
        await _settle();

        attention.setActiveView(_feedDest, AttentionView.unread);
        await _settle();
        unreadPage.complete(_feed(unread: 100, items: cached));
        await _settle();

        repository.pendingMarkSeen.add(Completer<int>());
        unawaited(attention.markSeen(['r0']));
        await _settle();

        expect(_feedSession(attention).summary.unreadTotal, 100);
        expect(
          _feedSession(attention).pages[AttentionView.unread]!.items.map(
            (receipt) => receipt.id,
          ),
          contains('r0'),
          reason:
              'the `unread` view is `is_active_attention`; r0 is read but '
              'uncleared, so the server still returns it',
        );
        expect(
          _feedSession(attention).pages[AttentionView.unread]!.items
              .firstWhere((receipt) => receipt.id == 'r0')
              .isSeen,
          isTrue,
          reason: 'the read axis did move',
        );
      },
    );

    test(
      'mark-all is optimistic and restores unread rows after failure',
      () async {
        final initial = Completer<AttentionFeed>();
        final rejected = Completer<int>();
        repository.pendingFetches.add(initial);
        repository.pendingMarkAllSeen.add(rejected);
        accounts.emit('account-a');
        await _settle();
        initial.complete(
          _feed(
            unread: 2,
            items: [
              _receipt(id: 'one'),
              _receipt(id: 'two'),
            ],
          ),
        );
        await _settle();

        final command = attention.markAllSeen();
        await _settle();
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.every(
            (receipt) => receipt.isSeen,
          ),
          isTrue,
        );
        // CHANGES IN U15R-c: was `0`. "Read all" clears nothing, so it must
        // not announce an empty surface (R2, §4).
        expect(_feedSession(attention).summary.unreadTotal, 2);

        rejected.completeError(StateError('offline'));
        await expectLater(command, throwsStateError);
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.every(
            (receipt) => !receipt.isSeen,
          ),
          isTrue,
        );
        expect(_feedSession(attention).summary.unreadTotal, 2);
      },
    );

    test(
      'optimistic unsee restores unread and rolls back on failure',
      () async {
        final initial = Completer<AttentionFeed>();
        final rejected = Completer<int>();
        repository.pendingFetches.add(initial);
        repository.pendingMarkUnseen.add(rejected);
        accounts.emit('account-a');
        await _settle();
        initial.complete(_feed(unread: 0, items: [_seenReceipt()]));
        await _settle();

        final command = attention.markUnseen(['receipt-1']);
        await _settle();
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isFalse,
        );
        // CHANGES IN U15R-c: was `1`. Marking unread is the read axis too.
        expect(_feedSession(attention).summary.unreadTotal, 0);

        rejected.completeError(StateError('offline'));
        await expectLater(command, throwsStateError);
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isTrue,
        );
        expect(_feedSession(attention).summary.unreadTotal, 0);
      },
    );

    test('queued unsee runs after in-flight markSeen', () async {
      final initial = Completer<AttentionFeed>();
      final seenRefresh = Completer<AttentionFeed>();
      final unseenRefresh = Completer<AttentionFeed>();
      final mark = Completer<int>();
      final unsee = Completer<int>();
      repository.pendingFetches.addAll([initial, seenRefresh, unseenRefresh]);
      repository.pendingMarkSeen.add(mark);
      repository.pendingMarkUnseen.add(unsee);
      accounts.emit('account-a');
      await _settle();
      initial.complete(_feed());
      await _settle();

      final seenCommand = attention.markSeen(['receipt-1']);
      await _settle();
      final unseenCommand = attention.markUnseen(['receipt-1']);
      await _settle();
      expect(repository.markUnseenCalls, isEmpty);

      mark.complete(1);
      await seenCommand;
      await _settle();
      expect(repository.markUnseenCalls, [
        ['receipt-1'],
      ]);
      unsee.complete(1);
      seenRefresh.complete(_feed(unread: 0, items: [_seenReceipt()]));
      unseenRefresh.complete(_feed());
      await unseenCommand;
      await _settle();
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
        isFalse,
      );
    });

    test('zero-row unsee drops overlay instead of pinning unread', () async {
      final initial = Completer<AttentionFeed>();
      final refresh = Completer<AttentionFeed>();
      final unsee = Completer<int>();
      repository.pendingFetches.addAll([initial, refresh]);
      repository.pendingMarkUnseen.add(unsee);
      accounts.emit('account-a');
      await _settle();
      initial.complete(_feed(unread: 0, items: [_seenReceipt()]));
      await _settle();

      final command = attention.markUnseen(['receipt-1']);
      await _settle();
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
        isFalse,
      );

      unsee.complete(0);
      refresh.complete(_feed(unread: 0, items: [_seenReceipt()]));
      await command;
      await _settle();
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
        isTrue,
      );
      expect(_feedSession(attention).summary.unreadTotal, 0);
    });

    // U17b — the *overlay* is the read axis and survives a mid-flight
    // refresh; `unreadTotal` is not part of it. Before U10b redefined that
    // field as active attention, this test asserted the queued unsee held the
    // total at 1 against a server saying 0. Post-U10b the server's number is
    // the only source for it (and an uncleared optional receipt would never
    // be reported as 0 in the first place), so what is pinned here now is the
    // overlay: `isSeen` stays false across every refresh, and the total is
    // whatever the server last said.
    test(
      'refresh during queued unsee keeps the overlay, not the total',
      () async {
        final initial = Completer<AttentionFeed>();
        final midRefresh = Completer<AttentionFeed>();
        final afterSeen = Completer<AttentionFeed>();
        final afterUnsee = Completer<AttentionFeed>();
        final mark = Completer<int>();
        final unsee = Completer<int>();
        repository.pendingFetches.addAll([
          initial,
          midRefresh,
          afterSeen,
          afterUnsee,
        ]);
        repository.pendingMarkSeen.add(mark);
        repository.pendingMarkUnseen.add(unsee);
        accounts.emit('account-a');
        await _settle();
        initial.complete(_feed());
        await _settle();

        unawaited(attention.markSeen(['receipt-1']));
        await _settle();
        unawaited(attention.markUnseen(['receipt-1']));
        await _settle();
        expect(_feedSession(attention).summary.unreadTotal, 1);
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isFalse,
        );

        realtimePort.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.notification,
            aggregateId: 'account-a',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await _settle();
        midRefresh.complete(_feed(unread: 0, items: [_seenReceipt()]));
        await _settle();
        expect(
          _feedSession(attention).summary.unreadTotal,
          0,
          reason:
              "the total is the server's active-attention count, and a "
              'queued read-axis ack is not a delta on it (§3)',
        );
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isFalse,
        );

        mark.complete(1);
        await _settle();
        afterSeen.complete(_feed(unread: 0, items: [_seenReceipt()]));
        unsee.complete(1);
        afterUnsee.complete(_feed());
        await _settle();
        expect(
          _feedSession(attention).summary.unreadTotal,
          1,
          reason: 'and it follows the server back up when the server says so',
        );
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isFalse,
        );
      },
    );

    test('markAllSeen waits so a later unsee still wins', () async {
      final initial = Completer<AttentionFeed>();
      final allSeen = Completer<int>();
      final unsee = Completer<int>();
      final afterAllSeen = Completer<AttentionFeed>();
      final afterUnsee = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([initial, afterAllSeen, afterUnsee]);
      repository.pendingMarkAllSeen.add(allSeen);
      repository.pendingMarkUnseen.add(unsee);
      accounts.emit('account-a');
      await _settle();
      initial.complete(
        _feed(
          unread: 1,
          items: [_receipt()],
        ),
      );
      await _settle();

      unawaited(attention.markAllSeen());
      await _settle();
      final unseenCommand = attention.markUnseen(['receipt-1']);
      await _settle();
      expect(repository.markUnseenCalls, isEmpty);
      expect(repository.markAllSeenCalls, 1);

      allSeen.complete(1);
      await _settle();
      expect(repository.markUnseenCalls, [
        ['receipt-1'],
      ]);
      unsee.complete(1);
      afterAllSeen.complete(_feed(unread: 0, items: [_seenReceipt()]));
      afterUnsee.complete(_feed());
      await unseenCommand;
    });

    test('in-flight unsee delays markAllSeen', () async {
      final initial = Completer<AttentionFeed>();
      final unsee = Completer<int>();
      final allSeen = Completer<int>();
      final afterUnsee = Completer<AttentionFeed>();
      final afterAllSeen = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([initial, afterUnsee, afterAllSeen]);
      repository.pendingMarkUnseen.add(unsee);
      repository.pendingMarkAllSeen.add(allSeen);
      accounts.emit('account-a');
      await _settle();
      initial.complete(_feed(unread: 0, items: [_seenReceipt()]));
      await _settle();

      unawaited(attention.markUnseen(['receipt-1']));
      await _settle();
      unawaited(attention.markAllSeen());
      await _settle();
      expect(repository.markUnseenCalls, [
        ['receipt-1'],
      ]);
      expect(repository.markAllSeenCalls, 0);
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
        isTrue,
      );
      expect(_feedSession(attention).summary.unreadTotal, 0);

      unsee.complete(1);
      afterUnsee.complete(_feed());
      await _settle();
      expect(repository.markAllSeenCalls, 1);
      allSeen.complete(1);
      afterAllSeen.complete(_feed(unread: 0, items: [_seenReceipt()]));
      await _settle();
      expect(
        _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
        isTrue,
      );
      expect(_feedSession(attention).summary.unreadTotal, 0);
    });

    test(
      'account switch drops queued markAllSeen before it can hit the next account',
      () async {
        final first = Completer<AttentionFeed>();
        final second = Completer<AttentionFeed>();
        final allSeen = Completer<int>();
        repository.pendingFetches.addAll([first, second]);
        repository.pendingMarkAllSeen.add(allSeen);
        accounts.emit('account-a');
        await _settle();
        first.complete(_feed());
        await _settle();

        unawaited(attention.markAllSeen());
        await _settle();
        accounts.emit('account-b');
        await _settle();
        allSeen.complete(1);
        await _settle();
        second.complete(_feed(items: [_receipt(id: 'from-b')]));
        await _settle();
        expect(repository.markAllSeenCalls, 1);
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.id,
          'from-b',
        );
        expect(
          _feedSession(attention).pages[AttentionView.all]!.items.single.isSeen,
          isFalse,
        );
      },
    );

    test(
      'settling a live obligation refreshes without changing unread state',
      () async {
        final initial = Completer<AttentionFeed>();
        final refresh = Completer<AttentionFeed>();
        final settle = Completer<int>();
        repository.pendingFetches.addAll([initial, refresh]);
        repository.pendingSettles.add(settle);
        accounts.emit('account-a');
        await _settle();
        initial.complete(
          _feed(
            items: [_receipt().copyWith(requiresAction: true)],
          ),
        );
        await _settle();

        final command = attention.settle('receipt-1');
        await _settle();
        expect(repository.settles, [
          (receiptId: 'receipt-1', kind: 'resolved'),
        ]);
        expect(_feedSession(attention).summary.unreadTotal, 1);

        settle.complete(1);
        await _settle();
        expect(repository.fetchCalls, 2);
        refresh.complete(_feed(items: const []));
        await command;
        expect(_feedSession(attention).summary.unreadTotal, 1);
      },
    );

    test('History search normalizes and survives pagination', () async {
      const history = AttentionFeedDestinationId.history;
      attention
        ..detachFeedSession(_feedDest)
        ..attachFeedSession(history);
      final initial = Completer<AttentionFeed>();
      final searched = Completer<AttentionFeed>();
      final next = Completer<AttentionFeed>();
      repository.pendingFetches.addAll([initial, searched, next]);
      accounts.emit('account-a');
      await _settle();
      initial.complete(
        AttentionFeed(
          summary: const AttentionSummary(unreadTotal: 2),
          page: AttentionFeedPage(
            items: [_receipt(id: 'one')],
            nextCursor: 'page-two',
          ),
        ),
      );
      await _settle();

      attention.setSearch(history, '  needle  ');
      await _settle();
      searched.complete(
        AttentionFeed(
          summary: const AttentionSummary(unreadTotal: 2),
          page: AttentionFeedPage(
            items: [_receipt(id: 'one')],
            nextCursor: 'page-two',
          ),
        ),
      );
      await _settle();
      final loadNext = attention.fetchNextPage(destinationId: history);
      await _settle();
      next.complete(_feed(items: [_receipt(id: 'two')]));
      await loadNext;

      expect(repository.fetches, [
        (
          view: AttentionView.all,
          cursor: null,
          search: null,
          surface: null,
        ),
        (
          view: AttentionView.all,
          cursor: null,
          search: 'needle',
          surface: null,
        ),
        (
          view: AttentionView.all,
          cursor: 'page-two',
          search: 'needle',
          surface: null,
        ),
      ]);
    });

    test(
      'room-bridge notification fan-out reconciles another client after an ack',
      () async {
        final secondRepository = _Repository();
        final secondAccounts = _Accounts();
        final secondRealtime = buildTestRealtimeSync();
        final secondSessions = FeedSessionRegistry();
        final secondAttention = buildAttentionCase(
          repository: secondRepository,
          accounts: secondAccounts,
          realtimeSyncCase: secondRealtime.case_,
          blockCase: noopBlockCase(),
          feedSessions: secondSessions,
          logger: Logger('attention-case-second-client-test'),
        );
        secondAttention.attachFeedSession(_feedDest);
        addTearDown(secondAttention.dispose);
        addTearDown(secondAccounts.dispose);
        addTearDown(secondRealtime.port.dispose);

        final first = Completer<AttentionFeed>();
        final second = Completer<AttentionFeed>();
        repository.pendingFetches.add(first);
        secondRepository.pendingFetches.add(second);
        accounts.emit('account-a');
        secondAccounts.emit('account-a');
        await _settle();
        first.complete(_feed());
        second.complete(_feed());
        await _settle();

        final remoteRefresh = Completer<AttentionFeed>();
        secondRepository.pendingFetches.add(remoteRefresh);
        // The server room bridge publishes the same account-scoped notification
        // hint as explicit acknowledgement writes.
        secondRealtime.port.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.notification,
            aggregateId: 'account-a',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await _settle();
        remoteRefresh.complete(_feed(unread: 0, items: [_seenReceipt()]));
        await _settle();

        expect(_feedSession(secondAttention).summary.unreadTotal, 0);
        expect(
          _feedSession(
            secondAttention,
          ).pages[AttentionView.all]!.items.single.isSeen,
          isTrue,
        );
      },
    );
  });
}
