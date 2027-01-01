import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/platform/tab_attention_indicator.dart';
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/inbox_navbar_item.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/model/tab_attention_display.dart';
import 'package:tentura/ui/widget/tab_attention_scope.dart';

import '../../support/activity_quiet_forwards_client.dart';
import '../../support/activity_quiet_forwards_contract.dart';
import '../../support/attention_case_factory.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/home_navigation_test_support.dart';
import '../../support/noop_attention_actor_profiles.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/statement_app_harness.dart' show accountA;
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import '../inbox/activity_forward_removal_support.dart';
import '../inbox/activity_quiet_group_support.dart';
import 'support/noop_invite_setup_port.dart';

const _history = AttentionFeedDestinationId.history;
const _activity = AttentionFeedDestinationId.activityStream;

// Only HTTP is replaced. These tests exercise Ferry, the repository mapper,
// AttentionCase, both destination cubits, the production Updates pane, and
// the title channel of TabAttentionController. Browser reload/scroll and
// document.title itself require the web integration runner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final rail in [true, false]) {
    testWidgets(
      'Personal hide and return refresh Requests only (rail: $rail)',
      (tester) async {
        if (rail) {
          await tester.binding.setSurfaceSize(const Size(1440, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
        } else {
          await usePhoneSurface(tester);
        }
        final server = _Server()..myDeskCount = 1;
        final sent = <WireSent>[];
        late HomeAttentionCubit home;
        late ConstellationFieldHideCase hides;
        late Future<void> Function() closeRemote;
        final hidden = <String>{};
        await tester.runAsync(
          () => withRemoteWire(
            {},
            sent,
            (remote) async {
              final h = _Harness(remote, sent);
              hides = ConstellationFieldHideCase(
                ConstellationFieldHideRepository(remote),
                ConstellationStoreFixture(
                  ConstellationRepository(remote),
                  accountId: 'Uviewer000001',
                ).store,
              );
              home = HomeAttentionCubit(
                h.attention,
                h.accounts,
                Logger('requests-hide'),
                hides,
              );
              addTearDown(() async {
                await home.close();
                hides.dispose();
                await h.dispose();
                await closeRemote();
              });
              h.accounts.signIn();
              await _until(
                () => home.state.surfaceSummaryLoaded && hides.ready,
                'first projection',
              );
            },
            responseFor: (request) async {
              if (request.operationName == 'FieldHiddenItems') {
                return {
                  'fieldHiddenItems': [
                    for (final id in hidden)
                      {
                        'targetKind': 0,
                        'targetId': id,
                        'title': id,
                        'authorId': 'other',
                        'hiddenAt': '2027-01-01T10:00:00Z',
                      },
                  ],
                };
              }
              return server.respond(request);
            },
            deferClose: (close) => closeRemote = close,
          ),
        );
        await pumpHomeNavigation(
          tester,
          home,
          rail: rail,
          locale: const Locale('ru'),
          textScale: 1.3,
        );
        expect(
          requestsMarkers(tester),
          showsRequestsMarkers(count: 1, unread: true),
        );
        for (final (count, dot) in [
          (0, true),
          (0, false),
          (1, false),
          (1, true),
        ]) {
          await tester.runAsync(() async {
            hidden
              ..clear()
              ..addAll([if (count == 0) 'obligation', if (!dot) 'update']);
            server
              ..myDeskCount = count
              ..myDeskDot = dot;
            await hides.refresh();
            await _until(
              () =>
                  home.state.surfaceMyDeskCount == count &&
                  home.state.surfaceMyDeskDot == dot,
              'hide projection $count/$dot',
            );
          });
          await tester.pumpAndSettle();
          expect(
            requestsMarkers(tester),
            showsRequestsMarkers(count: count, unread: dot),
          );
          expect(home.state.surfaceForYouDot, isTrue);
        }
        expect(
          sent.map((r) => r.operationName),
          everyElement(
            isIn([
              'AttentionSurfaceSummary',
              'FieldHiddenItems',
              'AttentionFeed',
            ]),
          ),
        );
      },
    );
  }

  testWidgets(
    'Requests navigation follows independent count and dot changes from the server',
    (tester) async {
      await usePhoneSurface(tester);
      final server = _Server()
        ..myDeskCount = 2
        ..myDeskDot = true;
      final sent = <WireSent>[];
      late _Harness h;
      late HomeAttentionCubit home;
      late Future<void> Function() closeRemote;

      Future<void> waitForSummary(int count, bool dot) => _until(
        () =>
            home.state.surfaceSummaryLoaded &&
            home.state.surfaceMyDeskCount == count &&
            home.state.surfaceMyDeskDot == dot,
        'the attention summary $count/$dot',
      );
      await tester.runAsync(
        () => withRemoteWire(
          {},
          sent,
          (remote) async {
            h = _Harness(remote, sent);
            home = HomeAttentionCubit(
              h.attention,
              h.accounts,
              Logger('requests-nav-wire'),
            );
            addTearDown(() async {
              await home.close();
              await h.dispose();
              await closeRemote();
            });
            h.accounts.signIn();
            await waitForSummary(2, true);
          },
          responseFor: server.respond,
          deferClose: (close) => closeRemote = close,
        ),
      );

      await pumpHomeNavigation(tester, home);
      final initial = requestsMarkers(tester);
      for (final (count, dot) in [(2, false), (0, true), (0, false)]) {
        final readsBefore = sent
            .where((r) => r.operationName == 'AttentionSurfaceSummary')
            .length;
        await tester.runAsync(() async {
          server
            ..myDeskCount = count
            ..myDeskDot = dot;
          h.sync.port.emitCatchUp(accountId: 'Uviewer000001');
          await waitForSummary(count, dot);
        });
        await tester.pumpAndSettle();
        expect(
          sent
              .where((r) => r.operationName == 'AttentionSurfaceSummary')
              .length,
          greaterThan(readsBefore),
        );
        expect(
          requestsMarkers(tester),
          showsRequestsMarkers(count: count, unread: dot),
        );
      }
      expect(initial, showsRequestsMarkers(count: 2, unread: true));
    },
  );

  test('sign-in without a mounted feed uses the account-wide count', () async {
    await _exercise(_Server(), (h) async {
      h.accounts.signIn();
      await _drain();
      await _titleTick();
      expect(h.attention.snapshot.summary.unreadTotal, 33);
      expect(h.indicator.titles.last.count, 33);
    });
  });

  for (final historyFirst in [true, false]) {
    test(
      'Updates keeps 33 and its rows when startup '
      '${historyFirst ? 'history finishes before Activity' : 'Activity finishes before history'}',
      () async {
        final server = _Server()..holdHeads = true;
        await _exercise(server, (h) async {
          h.accounts.signIn();
          await _drain();
          final history = h.mount(_history);
          final projectedCounts = <int>[];
          final subscription = history.stream.listen(
            (state) => projectedCounts.add(state.summary.unreadTotal),
          );
          try {
            await _until(() => server.hasHeldHead(null), 'history request');
            server.release(historyFirst ? null : 'activity');
            await _drain();
            await _titleTick();
            final firstRows = historyFirst
                ? history.state.items.toList()
                : null;
            server.release(historyFirst ? 'activity' : null);
            await _until(() => history.state.firstLoadDone, 'history rows');
            await _drain();
            await _titleTick();
            expect(history.state.items.map((row) => row.id), [
              'Nactivity0001',
              'Nmywork000001',
            ]);
            if (firstRows != null) expect(history.state.items, firstRows);
            expect(
              projectedCounts,
              isNot(contains(15)),
              reason: 'Activity must never become the Updates summary',
            );
            expect(history.state.summary.unreadTotal, 33);
            expect(h.indicator.titles.last.count, 33);
            expect(
              h.indicator.titles.map((display) => display.count),
              isNot(contains(15)),
            );
          } finally {
            await subscription.cancel();
          }
        });
      },
    );
  }

  for (final historyAttachedFirst in [true, false]) {
    for (final historyCompletedFirst in [true, false]) {
      test(
        'refresh preserves each destination count with '
        '${historyAttachedFirst ? 'history' : 'Activity'} attached first and '
        '${historyCompletedFirst ? 'history' : 'Activity'} completed first',
        () async {
          final server = _Server();
          await _exercise(server, (h) async {
            await h.seed(historyAttachedFirst: historyAttachedFirst);
            final history = h.cubits[_history]!;
            final activity = h.cubits[_activity]!;
            final priorRows = history.state.items.toList();
            expect(history.state.summary.unreadTotal, 33);
            await _titleTick();
            h.indicator.titles.clear();
            server.holdHeads = true;
            h.sync.port.emitChange(
              const RealtimeEntityChange(
                kind: RealtimeEntityKind.notification,
                aggregateId: 'Uviewer000001',
                operation: RealtimeOperation.update,
                source: RealtimeChangeSource.serverInvalidation,
              ),
            );
            await _until(
              () => server.hasHeldHead(null) && server.hasHeldHead('activity'),
              'both destination refresh requests',
            );
            server.release(historyCompletedFirst ? null : 'activity');
            await _drain();
            server.release(historyCompletedFirst ? 'activity' : null);
            await _drain();
            await _titleTick();
            expect(history.state.items, priorRows);
            expect(
              (
                history.state.summary.unreadTotal,
                activity.state.summary.unreadTotal,
                h.attention.snapshot.summary.unreadTotal,
              ),
              (33, 15, 33),
              reason:
                  'feeds keep their own counts; the title keeps the account total',
            );
            expect(
              h.indicator.titles.map((display) => display.count),
              everyElement(33),
            );
          });
        },
      );
    }
  }

  for (final destination in [_activity, _history]) {
    test(
      'loading more ${destination == _history ? 'Updates' : 'Activity'} '
      'rows does not replace the Updates or account count',
      () async {
        final server = _Server()
          ..accountWideCount = 13
          ..historyCount = 13;
        await _exercise(server, (h) async {
          await h.seed();
          final history = h.cubits[_history]!;
          final paged = h.cubits[destination]!;
          expect(history.state.summary.unreadTotal, 13);
          expect(paged.state.hasNextPage, isTrue);
          await _titleTick();
          final priorRows = history.state.items.toList();
          final requestsBefore = h.sent.length;
          await paged.loadNextPage();
          await _drain();
          await _titleTick();
          expect(
            paged.state.items.any((row) => row.id == 'Npage00000001'),
            isTrue,
          );
          expect(
            h.sent.skip(requestsBefore).map((request) => request.operationName),
            everyElement('AttentionFeed'),
            reason: 'pagination performs no read or clear',
          );
          expect(
            history.state.items.take(priorRows.length).toList(),
            priorRows,
          );
          expect(
            (
              history.state.summary.unreadTotal,
              h.attention.snapshot.summary.unreadTotal,
              h.indicator.titles.last.count,
            ),
            (13, 13, 13),
            reason: 'a page with 5 cannot replace the account summary of 13',
          );
        });
      },
    );

    test(
      'search text in ${destination == _history ? 'Updates' : 'Activity'} '
      'keeps filtered counts out of the account title',
      () async {
        await _exercise(_Server(), (h) async {
          await h.seed();
          final history = h.cubits[_history]!;
          final searched = h.cubits[destination]!;
          expect(history.state.summary.unreadTotal, 33);
          await _titleTick();
          searched.setSearch('Событие');
          await _expectSearchResult(h, destination);
          await _drain();
          await _titleTick();
          expect(
            searched.state.summary.unreadTotal,
            destination == _history ? 33 : 15,
          );
          expect(history.state.summary.unreadTotal, 33);
          expect(h.attention.snapshot.summary.unreadTotal, 33);
          expect(h.indicator.titles.last.count, 33);
        });
      },
    );
  }

  test(
    'optimistic un-clear changes only feeds containing that receipt',
    () async {
      final server = _Server()..includeClearedMyWork = true;
      await _exercise(server, (h) async {
        await h.seed();
        final history = h.cubits[_history]!;
        final activity = h.cubits[_activity]!;
        expect(history.state.items.last.isCleared, isTrue);
        expect(
          activity.state.items.any((row) => row.id == 'Ncleared00001'),
          isFalse,
        );
        final mutation = history.markUnseen('Ncleared00001');
        try {
          await _until(() => server.unreadRequested, 'un-clear mutation');
          await _drain();
          expect(history.state.items.last.isCleared, isFalse);
          expect(
            (
              history.state.summary.unreadTotal,
              activity.state.summary.unreadTotal,
              h.attention.snapshot.summary.unreadTotal,
            ),
            (34, 15, 34),
            reason: 'the un-cleared My Desk receipt is absent from Activity',
          );
        } finally {
          server.unreadGate.complete();
          await mutation;
        }
      });
    },
  );

  for (final historyFirst in [true, false]) {
    testWidgets(
      'Russian Updates badge and title keep 33 when '
      '${historyFirst ? 'history completes before Activity' : 'Activity completes before history'}',
      (tester) async {
        final server = _Server()..holdHeads = true;
        await _phoneScenario(
          tester,
          server,
          (h) async {
            h.accounts.signIn();
            await _drain();
            // A fixed startup may fetch only the account total. Mount Activity
            // explicitly as well, so both destination responses are still raced.
            h.mount(_activity);
            final history = h.mount(_history);
            await _until(
              () =>
                  server.hasPendingHead(null) &&
                  server.hasPendingHead('activity'),
              'both HTTP responses held at the transport boundary',
            );
            expect(server.completedFeedSurfaces, isEmpty);
            final first = historyFirst ? null : 'activity';
            final second = historyFirst ? 'activity' : null;
            server.release(first);
            await _until(
              () => server.completedFeedSurfaces.contains(first),
              'the first feed response',
            );
            await _drain();
            await _titleTick();
            expect(server.hasPendingHead(second), isTrue);
            expect(server.completedFeedSurfaces, isNot(contains(second)));
            final firstRows = historyFirst
                ? history.state.items.toList()
                : null;
            server.release(second);
            await _until(
              () =>
                  server.completedFeedSurfaces.contains(second) &&
                  history.state.firstLoadDone,
              'the delayed feed response and the history rows',
            );
            await _drain();
            await _titleTick();
            expect(
              server.completedFeedSurfaces.indexOf(first),
              lessThan(server.completedFeedSurfaces.indexOf(second)),
            );
            if (firstRows != null) expect(history.state.items, firstRows);
          },
          (h) {
            _expectRows(tester);
            _expectRussianBadgeLayout(tester);
            expect(
              _renderedUnreadCount(tester),
              33,
              reason: 'the Updates badge stays 33 after both feed responses',
            );
            expect(h.indicator.titles.last.count, 33);
            expect(
              h.indicator.titles.map((display) => display.count),
              isNot(contains(15)),
              reason:
                  'neither completion order may publish Activity to the title',
            );
          },
        );
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );
  }

  testWidgets(
    'Russian Updates badge keeps its destination count when reconcile changes the account title',
    (tester) async {
      final server = _Server();
      await _phoneScenario(
        tester,
        server,
        (h) async {
          await h.seed();
          server.accountWideCount = 40;
          final repaired = await h.attention.reconcile();
          expect(repaired.createdObligationCount, 0);
          expect(
            h.sent.any(
              (request) => request.operationName == 'AttentionReconcile',
            ),
            isTrue,
          );
          await _drain();
          await _titleTick();
        },
        (h) {
          _expectRows(tester);
          _expectRussianBadgeLayout(tester);
          expect(
            (
              _renderedUnreadCount(tester),
              h.attention.snapshot.summary.unreadTotal,
              h.indicator.titles.last.count,
            ),
            (33, 40, 40),
            reason:
                'the account total is authoritative for the title; Updates keeps its own feed summary',
          );
        },
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  for (final destination in [_activity, _history]) {
    testWidgets(
      'Russian Updates badge and title keep 13 after '
      '${destination == _history ? 'Updates' : 'Activity'} pagination',
      (tester) async {
        final server = _Server()
          ..accountWideCount = 13
          ..historyCount = 13;
        await _phoneScenario(
          tester,
          server,
          (h) async {
            await h.seed();
            final paged = h.cubits[destination]!;
            final history = h.cubits[_history]!;
            final priorRows = history.state.items.toList();
            expect(history.state.summary.unreadTotal, 13);
            expect(paged.state.hasNextPage, isTrue);
            await paged.loadNextPage();
            await _drain();
            await _titleTick();
            expect(
              paged.state.items.any((row) => row.id == 'Npage00000001'),
              isTrue,
            );
            expect(
              history.state.items.take(priorRows.length).toList(),
              priorRows,
            );
          },
          (h) {
            _expectRows(tester, rowCount: destination == _history ? 3 : 2);
            _expectRussianBadgeLayout(tester);
            expect(
              (
                _renderedUnreadCount(tester),
                h.attention.snapshot.summary.unreadTotal,
                h.indicator.titles.last.count,
                h.cubits[destination]!.state.summary.unreadTotal,
              ),
              (13, 13, 13, destination == _history ? 13 : 5),
              reason:
                  'the destination page is loaded without borrowing its 5 for Updates',
            );
          },
        );
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    testWidgets(
      'Russian Updates badge and title keep 33 after '
      '${destination == _history ? 'Updates' : 'Activity'} search text changes',
      (tester) async {
        await _phoneScenario(
          tester,
          _Server(),
          (h) async {
            await h.seed();
            h.cubits[destination]!.setSearch('Событие');
            await _expectSearchResult(h, destination);
            await _drain();
            await _titleTick();
          },
          (h) {
            if (destination == _history) {
              expect(find.byType(UpdatesFeedTile), findsOneWidget);
              expect(find.text('Событие найдено'), findsOneWidget);
              expect(find.text('Событие My Desk'), findsNothing);
            } else {
              _expectRows(tester);
            }
            _expectRussianBadgeLayout(tester);
            expect(
              (
                _renderedUnreadCount(tester),
                h.attention.snapshot.summary.unreadTotal,
                h.indicator.titles.last.count,
                h.cubits[destination]!.state.summary.unreadTotal,
              ),
              (33, 33, 33, destination == _history ? 33 : 15),
              reason:
                  'search text preserves the Updates badge and account title',
            );
            expect(tester.takeException(), isNull);
          },
        );
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );
  }

  for (final quiet in [true, false]) {
    testWidgets(
      'the Activity tab has ${quiet ? 'no dot for a Request that is '
                'only in Quiet' : 'a dot for a Request forwarded as usual'}',
      (
        tester,
      ) async {
        const beaconId = 'Bforward00001';
        final sent = <WireSent>[];
        late HomeAttentionCubit home;
        late _Harness h;
        await tester.runAsync(
          () => withRemoteWire(
            {
              'AttentionSurfaceSummary': {
                '__typename': 'query_root',
                'attentionSurfaceSummary': {
                  '__typename': 'v2_AttentionSurfaceSummary',
                  'myDeskDot': false,
                  'myDeskCount': 0,
                  'forYouDot': !quiet,
                  'forYouSweepEligible': false,
                  'forYouReceiptSweepEligible': false,
                  'unreadTotal': quiet ? 0 : 1,
                  'needsYouTotal': 0,
                },
              },
              'AttentionMarkers': {
                'attentionMarkers': {
                  'unreadBeaconIds': [if (!quiet) beaconId],
                },
              },
              'AttentionLiveObligations': {'liveObligationBeacons': <String>[]},
              QuietPageWire.document: wireQuietPage([
                if (quiet) wireQuietItem(beaconId),
              ]),
            },
            sent,
            (remote) async {
              h = _Harness(remote, sent);
              home = HomeAttentionCubit(
                h.attention,
                h.accounts,
                Logger('activity-tab-dot'),
              );
              h.accounts.signIn();
              await _drain();
              // The viewer's inbox holds the Request either way.
              home
                ..reportInboxSnapshot(
                  accountId: 'Uviewer000001',
                  beaconIds: {beaconId},
                  loaded: true,
                )
                ..reportMyWorkSnapshot(
                  accountId: 'Uviewer000001',
                  beaconIds: const {},
                  loaded: true,
                );
              // Reading the Quiet list lights nothing either.
              final page = await ActivityQuietClient(h.attention).page();
              expect(
                [for (final item in page.items) item.beaconId],
                [if (quiet) beaconId],
              );
              await _until(
                () =>
                    home.state.surfaceSummaryLoaded &&
                    home.state.markerQueryComplete,
                'the summary and the markers',
              );
            },
          ),
        );
        try {
          await tester.pumpWidget(
            BlocProvider<HomeAttentionCubit>.value(
              value: home,
              child: const MaterialApp(
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: Scaffold(body: InboxNavbarItem()),
              ),
            ),
          );
          expect(find.byType(Badge), quiet ? findsNothing : findsOneWidget);
        } finally {
          await tester.runAsync(() async {
            await home.close();
            await h.dispose();
          });
        }
      },
    );
  }

  late ForwardedItem quietItem;
  quietGroupTest(
    'the Activity tab has no dot while only the Quiet group has items, and '
    'gets one from a usual forward',
    items: () => [quietItem = quietRequest(1), quietPost(2)],
    body: (viewer, group) async {
      final dot = find.descendant(
        of: find.byType(InboxNavbarItem),
        matching: find.byType(Badge),
      );
      group.expectHeader('Quiet: Alex · 2');
      expect(find.byType(InboxNavbarItem), findsOneWidget);
      expect(dot, findsNothing, reason: 'while the group is closed');

      await group.toggle();
      expect(group.items, contains(quietItem.id));
      expect(dot, findsNothing, reason: 'while the group is open');

      final usual = usualRequest();
      viewer.server
        ..items.insert(0, usual)
        ..hint(RealtimeEntityKind.inboxItem, usual.id)
        ..hint(RealtimeEntityKind.notification, accountA.id);
      // The dot waits for the refreshed inbox and its markers.
      for (var round = 0; round < 6 && dot.evaluate().isEmpty; round++) {
        await viewer.app.settle();
        await viewer.tester.pump(const Duration(seconds: 1));
      }

      expect(group.normalItems, [usual.id]);
      expect(dot, findsOneWidget);
      group.expectHeader('Quiet: Alex · 2');
    },
  );
}

Future<void> _expectSearchResult(_Harness h, String destination) async {
  final cubit = h.cubits[destination]!;
  final expectedId = destination == _history
      ? 'Nsearch000001'
      : 'Nactivity0001';
  await _until(() {
    final session = h.attention.feedSession(destination);
    return session.searchText == 'Событие' &&
        session.pages.containsKey(session.activeView) &&
        cubit.state.searchText == 'Событие' &&
        cubit.state.items.length == 1 &&
        cubit.state.items.single.id == expectedId;
  }, 'destination rows with search text open');
  expect(cubit.state.refreshError, isNull);
}

Future<void> _phoneScenario(
  WidgetTester tester,
  _Server server,
  Future<void> Function(_Harness) load,
  void Function(_Harness) verify,
) async {
  late _Harness h;
  final sent = <WireSent>[];
  await tester.runAsync(
    () => withRemoteWire({}, sent, (remote) async {
      h = _Harness(remote, sent);
      try {
        await load(h);
      } finally {
        server.release(null);
        server.release('activity');
        await _drain();
      }
    }, responseFor: server.respond),
  );
  try {
    await _pumpHistory(tester, h.cubits[_history]!);
    verify(h);
  } finally {
    h.controller.dispose();
    unawaited(h.dispose());
  }
}

Future<void> _titleTick() =>
    Future<void>.delayed(const Duration(milliseconds: 300));

Future<void> _exercise(
  _Server server,
  Future<void> Function(_Harness) body,
) async {
  final sent = <WireSent>[];
  await withRemoteWire({}, sent, (remote) async {
    final h = _Harness(remote, sent);
    try {
      await body(h);
    } finally {
      server.release(null);
      server.release('activity');
      await _drain();
      await h.dispose();
    }
  }, responseFor: server.respond);
}

final class _Harness {
  _Harness(RemoteApiService remote, this.sent) {
    attention = buildAttentionCase(
      repository: AttentionRepository(remote),
      accounts: accounts,
      realtimeSyncCase: sync.case_,
      blockCase: noopBlockCase(),
      feedSessions: FeedSessionRegistry(),
      logger: Logger('attention-destination-counts'),
    );
    controller = TabAttentionController(
      indicator: indicator,
      attention: attention,
    );
  }

  final List<WireSent> sent;
  final accounts = _Accounts();
  final sync = buildTestRealtimeSync();
  final indicator = _TitleRecorder();
  final cubits = <String, UpdatesFeedCubit>{};
  late final AttentionCase attention;
  late final TabAttentionController controller;

  UpdatesFeedCubit mount(String destination) => cubits.putIfAbsent(
    destination,
    () => UpdatesFeedCubit(
      destinationId: destination,
      attention: attention,
      setup: NoopInviteAcceptedSetupPort(),
      realtime: sync.case_,
      actorProfiles: buildNoopAttentionActorProfiles(),
      logger: Logger('attention-destination-cubit'),
    ),
  );

  Future<void> seed({bool historyAttachedFirst = false}) async {
    accounts.signIn();
    await _drain();
    for (final id
        in historyAttachedFirst
            ? [_history, _activity]
            : [_activity, _history]) {
      mount(id);
      await _drain();
    }
    await cubits[_history]!.refresh();
    await _drain();
  }

  Future<void> dispose() async {
    controller.dispose();
    for (final cubit in cubits.values) {
      await cubit.close();
    }
    await attention.dispose();
    await accounts.close();
    await sync.port.dispose();
  }
}

final class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();
  @override
  Stream<String> get currentAccountChanges => _changes.stream;
  void signIn() => _changes.add('Uviewer000001');
  Future<void> close() => _changes.close();
}

final class _TitleRecorder extends TabAttentionIndicator {
  final titles = <TabAttentionDisplay>[];
  @override
  bool get isBackground => true;
  @override
  void apply(
    TabAttentionDisplay display,
    TenturaTabIndicatorStyle style, {
    required String baseTitle,
    bool applyTitle = true,
    bool applyFavicon = true,
    bool applyBadge = true,
  }) {
    if (applyTitle) titles.add(display);
  }
}

final class _Server {
  int accountWideCount = 33;
  int myDeskCount = 0;
  bool myDeskDot = true;
  final completedFeedSurfaces = <String?>[];
  int historyCount = 33;
  bool holdHeads = false;
  bool includeClearedMyWork = false;
  bool unreadRequested = false;
  final unreadGate = Completer<void>();
  final _held = <({String? surface, Completer<void> gate})>[];
  final _released = <String?>{};

  bool hasPendingHead(String? surface) => _held.any(
    (request) => request.surface == surface && !request.gate.isCompleted,
  );

  bool hasHeldHead(String? surface) =>
      _held.any((request) => request.surface == surface);

  void release(String? surface) {
    _released.add(surface);
    for (final request in _held.where(
      (request) => request.surface == surface,
    )) {
      if (!request.gate.isCompleted) request.gate.complete();
    }
  }

  // The requested account-summary contract includes History totals. The
  // current Ferry mapper ignores these fields: that missing adoption is the
  // regression being tested. Both authoritative operations carry the same
  // unscoped, search-free totals, independently of any destination's response.
  Map<String, dynamic> get accountSummary => {
    '__typename': 'v2_AttentionSurfaceSummary',
    'myDeskDot': myDeskDot,
    'myDeskCount': myDeskCount,
    'forYouDot': true,
    'forYouSweepEligible': true,
    'forYouReceiptSweepEligible': true,
    'unreadTotal': accountWideCount,
    'needsYouTotal': 0,
  };

  Future<Map<String, dynamic>> respond(WireSent request) async {
    if (request.operationName == 'AttentionSurfaceSummary') {
      return {
        '__typename': 'query_root',
        'attentionSurfaceSummary': accountSummary,
      };
    }
    if (request.operationName == 'AttentionReconcile') {
      return {
        '__typename': 'mutation_root',
        'attentionReconcile': {
          '__typename': 'v2_AttentionReconcileResult',
          'createdObligationCount': 0,
          'settledObligationCount': 0,
          'unrepairableObligationCount': 0,
          'summary': accountSummary,
        },
      };
    }
    if (request.operationName == 'AttentionMarkUnread') {
      unreadRequested = true;
      await unreadGate.future;
      return {'attentionMarkUnread': 1};
    }
    if (request.operationName != 'AttentionFeed') {
      throw StateError('Unexpected operation: ${request.operationName}');
    }
    final surface = request.variables['surface'] as String?;
    final nextPage = request.variables['cursor'] != null;
    final search =
        (request.variables['search'] as String?)?.isNotEmpty ?? false;
    expect(
      surface == AttentionSurface.activityWire && search,
      isFalse,
      reason: 'the Activity API rejects requests with nonblank search',
    );
    if (holdHeads && !nextPage && !_released.contains(surface)) {
      final gate = Completer<void>();
      _held.add((surface: surface, gate: gate));
      await gate.future;
    }
    completedFeedSurfaces.add(surface);
    final items = nextPage
        ? [_receipt('Npage00000001', 'Ещё событие', 'activity')]
        : search
        ? [_receipt('Nsearch000001', 'Событие найдено', 'activity')]
        : [
            _receipt('Nactivity0001', 'Событие Activity', 'activity'),
            if (surface == null)
              _receipt('Nmywork000001', 'Событие My Desk', 'myWork'),
            if (surface == null && includeClearedMyWork)
              _receipt('Ncleared00001', 'Завершённое событие', 'myWork')
                ..['clearedAt'] = '2026-11-01T10:00:00.000Z'
                ..['clearReason'] = 'manual',
          ];
    return {
      '__typename': 'query_root',
      'attentionFeed': {
        '__typename': 'v2_AttentionFeed',
        'summary': {
          '__typename': 'v2_AttentionSummary',
          'unreadTotal': nextPage || search
              ? 5
              : surface == null
              ? historyCount
              : 15,
          'needsYouTotal': 0,
        },
        'page': {
          '__typename': 'v2_AttentionPage',
          'nextCursor': nextPage || search ? null : 'next-page',
          'items': items,
        },
      },
    };
  }
}

Map<String, dynamic> _receipt(String id, String title, String surface) => {
  '__typename': 'v2_AttentionReceipt',
  'id': id,
  'category': 'requestProgress',
  'kind': 'newMessage',
  'priority': 'low',
  'title': title,
  'body': 'Короткий текст',
  'actionUrl': '/#/',
  'createdAt': '2026-11-01T08:00:00.000Z',
  'seenAt': null,
  'collapsedCount': 1,
  'beaconId': null,
  'coordinationItemId': null,
  'actorUserId': null,
  'sourceEventKey': id,
  'destinationKind': null,
  'targetEntityId': null,
  'presentationKey': null,
  'presentationPayloadJson': '{}',
  'inAppPreferenceClass': null,
  'requiresAction': false,
  'attentionThreadKey': null,
  'settlementKind': null,
  'settledAt': null,
  'clearedAt': null,
  'clearReason': null,
  'surface': surface,
  'itemKind': 'receipt',
  'forwardOutcome': null,
  'forwardCount': null,
  'digestCount': null,
  'eventTotal': null,
  'eventUnseenCount': null,
  'provenanceJson': null,
  'beaconAuthorId': null,
  'beaconAuthorName': null,
  'beaconAuthorImageId': null,
  'beaconImageId': null,
  'beaconEndAt': null,
  'allowsForward': null,
  'beaconTitle': null,
  'beaconKind': null,
  'postRootExcerpt': null,
  'postRootImageId': null,
  'eventsPreview': <Object?>[],
};

Future<void> _pumpHistory(WidgetTester tester, UpdatesFeedCubit cubit) async {
  const requiredPhoneSize = Size(375, 667);
  expect(kPhoneSurface, requiredPhoneSize);
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: kPhoneSurface),
      child: TenturaResponsiveScope(
        child: MaterialApp(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: BlocProvider.value(
              value: cubit,
              child: const UpdatesFeedPane(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(tester.getSize(find.byType(Scaffold)), requiredPhoneSize);
  final paneContext = tester.element(find.byType(UpdatesFeedPane));
  expect(MediaQuery.sizeOf(paneContext), requiredPhoneSize);
  expect(Localizations.localeOf(paneContext), const Locale('ru'));
}

void _expectRows(WidgetTester tester, {int rowCount = 2}) {
  expect(find.byType(UpdatesFeedTile), findsNWidgets(rowCount));
  expect(find.text('Событие Activity'), findsOneWidget);
  expect(find.text('Событие My Desk'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

int _renderedUnreadCount(WidgetTester tester) {
  final tab = find.byKey(const ValueKey<String>('updates-unread'));
  expect(tab, findsOneWidget);
  final count = find.descendant(
    of: tab,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Text && RegExp(r'^\d+$').hasMatch(widget.data ?? ''),
    ),
  );
  expect(count, findsOneWidget);
  return int.parse(tester.widget<Text>(count).data!);
}

void _expectRussianBadgeLayout(WidgetTester tester) {
  final tab = find.byKey(const ValueKey<String>('updates-unread'));
  expect(find.text('Непрочитанные'), findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: tab,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == 'Непрочитанные',
      ),
    ),
  );
  expect(paragraph.didExceedMaxLines, isFalse);
}

Future<void> _drain() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _until(bool Function() done, String description) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for $description');
}
