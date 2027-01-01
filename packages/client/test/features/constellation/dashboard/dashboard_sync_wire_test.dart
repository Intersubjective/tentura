import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/dashboard_read_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../data/service/_session_account_test_harness.dart'
    show NoopRealtimeSocketFactory;
import '../../../support/fake_clock_port.dart';
import '../../../support/field_journey.dart';
import '../../../support/statement_activity_wire.dart';
import '../../../support/statement_app_harness.dart';
import '../../../support/test_realtime_sync.dart';
import 'dashboard_fixture.dart';
import 'event_queue_journey.dart';
import 'news/news_expectations.dart';

const _global = RealtimeEntityKind.constellationField;
const _query = 'dashboardEvents';
const _garden = 'Сад';
const _barn = 'Сарай';
// For newRequest the publication timestamp on the wire is occurredAt.
// Keep even the Field card's schedule and last activity outside the lookback.
const _published = '2020-03-01T04:05:06.123456Z';
WireRow _treesCard() => {
  ...onMonday('trees', 'Деревья'),
  'startAt': _published,
  'lastActivityAt': _published,
};

List<WireRow> _pair() => mixedEvents().take(2).toList();
WireRow _gardenCard() => {...onMonday('garden', _garden), 'has_unread': true};

RealtimeEntityChange _change(RealtimeEntityKind kind, {String? actor}) =>
    RealtimeEntityChange(
      kind: kind,
      aggregateId: kind == _global ? 'global' : 'garden',
      actorUserId: actor,
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
    );

/// The same account-scoped wire answers serve each device. Freeze a response
/// before holding it, not at delivery time when permissions may have changed.
class _Server extends QueuePeer {
  _Server(super.rows, super.pageSize);
  final queries = <PeerRequest>[];
  final gates = <Completer<void>>[];
  final other = [dashboardEvent('private', title: 'Для Бориса')];
  Completer<void>? _next;
  bool offline = false;
  int delivered = 0;
  int get reads => queries.length;

  Completer<void> holdNext() {
    final gate = Completer<void>();
    gates.add(gate);
    return _next = gate;
  }

  @override
  void install(StatementApp app) {
    super.install(app);
    app.peer.surroundings.addAll(
      activitySurroundings(rows: (_) => [], unread: (_) => 7),
    );
    final answer = app.peer.surroundings[_query]! as DashboardAnswer;
    app.peer.answer(_query, (request) async {
      queries.add(request);
      if (request.account == accountB.id) {
        return snapshot(other, badges: ['private'], scope: 'B');
      }
      if (offline) throw http.ClientException('connection reset');
      final gate = _next;
      _next = null;
      final result = await answer(request);
      if (gate != null) await gate.future;
      delivered++;
      return result;
    });
  }
}

void _syncTest(
  String name,
  Future<void> Function(FieldJourney, _Server) check, {
  List<WireRow>? rows,
  List<WireRow>? requests,
  int pageSize = 150,
  Size window = queueWide,
}) {
  final server = _Server(rows ?? _pair(), pageSize);
  fieldTest(
    name,
    (field) async {
      try {
        expect(server.reads, greaterThan(0));
        // The selected day uses a different marker; keep Monday unselected.
        field.dashboard.selectDay(dashboardDay(dashboardMonday, 1));
        await field.app.settle(rounds: 2);
        await check(field, server);
      } finally {
        for (final gate in [...server.gates, server.holdWrite]) {
          if (gate != null && !gate.isCompleted) gate.complete();
        }
        await field.app.settle(rounds: 4);
      }
    },
    before: server.install,
    startInOverview: true,
    locale: const Locale('ru'),
    window: window,
    arrange: (wire) => wire.parts = {
      'loadedAt': dashboardMonday.toUtc().toIso8601String(),
      'requestsCapped': false,
      'requests': requests ?? [_gardenCard()],
    },
  );
}

extension on FieldJourney {
  Future<void> hint({
    RealtimeEntityKind kind = _global,
    String? actor,
    int times = 1,
  }) async {
    for (var i = 0; i < times; i++) {
      app.realtime.emitChange(_change(kind, actor: actor));
    }
    await app.settle();
    // Include both the Field's urgent spacing and a coalescer window.
    await tester.pump(const Duration(milliseconds: 2500));
    await app.settle();
  }

  void pair({required bool fresh}) {
    preview(fresh ? 2 : 1, fresh ? 1 : 0, [if (fresh) _garden, _barn]);
    expectMarkers(fresh);
    expect(dashboard.state.all.single.isNew, fresh);
  }

  List<FieldDashboard> record() {
    final states = <FieldDashboard>[];
    final sub = dashboard.stream.listen(states.add);
    addTearDown(sub.cancel);
    return states;
  }
}

void _expectBarn(FieldDashboard state) {
  expect(state.news.map((e) => e.beaconId), ['barn']);
  expect([state.totalUnread, state.newCount], [1, 0]);
  expect(state.all.where((e) => e.isNew), isEmpty);
}

void main() {
  _devices();
  _refreshes();
  _races();
  _revocation();
  _sessions();
}

void _refreshes() {
  for (final kind in [
    RealtimeEntityKind.beacon,
    RealtimeEntityKind.participant,
    RealtimeEntityKind.helpOffer,
    RealtimeEntityKind.constellationItem,
    _global,
  ]) {
    final cause = kind == RealtimeEntityKind.helpOffer
        ? 'an offer elsewhere'
        : 'enough help';
    _syncTest(
      '${kind.name} refreshes eligibility after $cause and preserves a joinable 2020 Request',
      (field, peer) async {
        expect(peer.rows.last['occurredAt'], _published);
        field.preview(3, 2, [_garden, _barn, 'Деревья']);
        expect(
          field.dashboard.state.all.singleWhere((e) => e.id == 'trees').isNew,
          isTrue,
        );
        final start = peer.reads;
        peer.rows.removeAt(0);
        field.server.parts['requests'] = [
          {
            ..._gardenCard(),
            if (kind == RealtimeEntityKind.helpOffer)
              'viewerHasActiveHelpOffer': true
            else
              'status': 8,
          },
          _treesCard(),
        ];
        await field.hint(kind: kind);
        expect(peer.reads, greaterThan(start));
        expect(
          peer.queries.skip(start).map((q) => q.account),
          everyElement(accountA.id),
        );
        field.preview(2, 1, [_barn, 'Деревья']);
        expect(
          field.dashboard.state.all.where((e) => e.isNew).map((e) => e.id),
          ['trees'],
        );
      },
      rows: [
        ..._pair(),
        dashboardEvent('trees', title: 'Деревья'),
      ],
      requests: [_gardenCard(), _treesCard()],
    );
  }

  for (final reason in [
    RealtimeCatchUpReason.webSocketReconnected,
    RealtimeCatchUpReason.appResumed,
    RealtimeCatchUpReason.webVisibilityRestored,
  ]) {
    _syncTest(
      '${reason.name} reconciles a missed read and keeps Overview live for undo',
      (
        field,
        peer,
      ) async {
        field.pair(fresh: true);
        final start = peer.reads;
        final original = field.dashboard;
        final garden = peer.rows.removeAt(0);
        field.app.realtime.emitCatchUp(accountId: accountA.id, reason: reason);
        await field.app.settle(rounds: 30);
        await field.tester.pump(const Duration(seconds: 3));
        await field.app.settle();
        expect(field.dashboard, same(original));
        expect(peer.reads, greaterThan(start));
        field.pair(fresh: false);
        // A catch-up may replace the Field, but must not end the live session.
        peer.rows.insert(0, garden);
        await field.hint();
        expect(field.dashboard, same(original));
        field.pair(fresh: true);
      },
    );
  }

  _syncTest(
    'a covered Field reconciles remote reads when the Home tab returns',
    (field, peer) async {
      field.pair(fresh: true);
      final original = field.dashboard;
      final bottom = find.byType(HomeBottomNavigationBar);
      final l10n = L10n.of(field.tester.element(bottom))!;
      Future<void> tapTab(String label) async {
        await field.tester.tap(inSurface(bottom, find.text(label)));
        await field.app.settle();
      }

      await tapTab(l10n.myWork);
      expect(field.app.address, kPathMyWork);
      expect(find.byType(FieldOverview), findsNothing);
      final garden = peer.rows.removeAt(0);
      await field.hint();
      await tapTab(l10n.constellationNavLabel);
      expect(field.app.address, kPathConstellation);
      expect(field.dashboard, same(original));
      field.pair(fresh: false);
      peer.rows.insert(0, garden);
      await field.hint();
      field.pair(fresh: true);
    },
    window: queuePhone,
  );

  _syncTest(
    'idle Overview never polls and a burst of twenty hints costs at most two queries',
    (field, peer) async {
      final before = peer.reads;
      const idle = Duration(minutes: 10);
      (GetIt.I<ClockPort>() as FakeClockPort).advance(idle);
      await field.tester.pump(idle);
      await field.app.settle();
      expect(peer.reads, before);
      // Restart the lazy graph window so a scheduled Field read cannot
      // satisfy the burst assertion instead of the Dashboard subscription.
      await field.refreshQueue();
      final afterLoad = peer.reads;
      peer.rows.removeAt(0);
      await field.hint(times: 20);
      expect(peer.reads - afterLoad, inInclusiveRange(1, 2));
      field.pair(fresh: false);
    },
  );

  _syncTest(
    'twenty hints during an outstanding refresh queue a single trailing snapshot',
    (field, peer) async {
      final before = peer.reads;
      final held = peer.holdNext();
      await field.hint();
      expect(peer.reads, before + 1);
      peer.rows.removeAt(0);
      await field.hint(times: 20);
      expect(peer.reads, before + 1);
      held.complete();
      await field.app.settle();
      await field.tester.pump(const Duration(seconds: 3));
      await field.app.settle();
      expect(peer.reads, before + 2);
      field.pair(fresh: false);
    },
  );

  _syncTest(
    'resizing mobile and desktop retains one live session and makes no redundant reads',
    (field, peer) async {
      final session = field.dashboard;
      final before = peer.reads;
      for (final window in [queuePhone, queueWide, queuePhone, queueWide]) {
        await field.resize(window);
        expect(field.dashboard, same(session));
        expect(peer.reads, before);
      }
      peer.rows.removeAt(0);
      await field.hint();
      expect(peer.reads, before + 1);
      expect(field.dashboard, same(session));
      field.pair(fresh: false);
    },
  );

  for (final own in [false, true]) {
    _syncTest(
      'global hints with ${own ? 'own' : 'no'} actor leave graph filters, chat and Activity alone',
      (field, peer) async {
        field.cubit.setFilterIncludeUnspecified(false);
        await field.app.settle();
        final filters = field.cubit.state.filters;
        expect(field.cubit.state.filterIncludeUnspecified, isFalse);
        final home = GetIt.I<HomeAttentionCubit>();
        final attention = home.state;
        expect(attention.surfaceForYouDot, isTrue);
        expect(field.cubit.state.field!.requests.single.hasUnread, isTrue);
        final loads = field.server.fieldReads;
        expect(loads, greaterThan(0));
        final lastLoad = field.cubit.state.field!.loadedAt;
        final roots = <String>[];
        final previous = field.app.peer.intercept;
        field.app.peer.intercept = (request) {
          if (request.url.path.endsWith('/graphql') &&
              request.body.isNotEmpty) {
            final json = jsonDecode(request.body) as Map<String, dynamic>;
            final doc = parseString(json['query'] as String);
            for (final op
                in doc.definitions.whereType<OperationDefinitionNode>()) {
              if (op.name?.value != json['operationName']) continue;
              roots.addAll(
                op.selectionSet.selections.whereType<FieldNode>().map(
                  (f) => f.name.value,
                ),
              );
            }
          }
          return previous?.call(request);
        };
        final garden = peer.rows.removeAt(0);
        for (final fresh in [false, true]) {
          if (fresh) peer.rows.insert(0, garden);
          final age = GetIt.I<ClockPort>().now().difference(lastLoad);
          expect(age, greaterThanOrEqualTo(Duration.zero));
          expect(age, lessThan(const Duration(minutes: 5)));
          await field.hint(actor: own ? accountA.id : null);
          expect(field.server.fieldReads, loads);
          expect(
            roots.where(
              RegExp(
                'chat|room|message|seen|attention|activity|inbox|unread|constellationField',
                caseSensitive: false,
              ).hasMatch,
            ),
            isEmpty,
          );
          expect(roots, contains(_query));
          roots.clear();
          expect(field.cubit.state.filters, filters);
          expect(home.state, attention);
          expect(field.cubit.state.field!.requests.single.hasUnread, isTrue);
          field.pair(fresh: fresh);
        }
      },
    );
  }
}

void _races() {
  _syncTest('a late response cannot overwrite a newer authorized snapshot', (
    field,
    peer,
  ) async {
    field.pair(fresh: true);
    final held = peer.holdNext();
    final before = peer.reads;
    await field.hint();
    expect(peer.reads, before + 1);
    final deliveries = peer.delivered;
    peer.rows.removeAt(0);
    // A changed displayed set forces an independent query even with Ferry's
    // in-flight sharing. Unlike another hint this is an explicit Field load.
    field.server.parts['requests'] = [
      _gardenCard(),
      onMonday('tools', 'Инструменты'),
    ];
    unawaited(field.cubit.load());
    await field.app.until(
      'newer query finishes first',
      () => peer.delivered > deliveries,
    );
    await field.app.settle();
    _expectBarn(field.dashboard.state);
    final states = field.record();
    held.complete();
    await field.app.until(
      'the original response arrives',
      () => peer.delivered > deliveries + 1,
    );
    await field.app.settle();
    [...states, field.dashboard.state].forEach(_expectBarn);
    field.preview(1, 0, [_barn]);
    expectMarkers(false);
  });

  for (final reject in [false, true]) {
    _syncTest(
      'an echoed snapshot preserves an optimistic dismissal until ${reject ? 'rejection' : 'confirmation'}',
      (field, peer) async {
        field.pair(fresh: true);
        peer.rejectWrite = reject;
        final write = peer.holdWrite = Completer<void>();
        await field.dismiss(0);
        field.pair(fresh: false);
        expect(undoButton, findsOneWidget);
        final states = field.record();
        final before = peer.delivered;
        await field.hint();
        [...states, field.dashboard.state].forEach(_expectBarn);
        expect(undoButton, findsOneWidget);
        final echoed = peer.delivered > before;
        states.clear();
        write.complete();
        await field.app.settle();
        expect(peer.commands, [readOne]);
        expect(argument(peer.writes.single, 'eventKey'), 'garden:newRequest');
        field.pair(fresh: reject);
        expect(find.text('Повторить'), reject ? findsOneWidget : findsNothing);
        if (reject) {
          expect(undoButton, findsNothing);
          var restored = false;
          for (final state in states) {
            if (state.totalUnread == 2) restored = true;
            if (restored) {
              expect(state.news.map((e) => e.title), [_garden, _barn]);
              expect([state.totalUnread, state.newCount], [2, 1]);
            } else {
              _expectBarn(state);
            }
          }
          expect(restored, isTrue);
        } else {
          expect(undoButton, findsOneWidget);
          states.forEach(_expectBarn);
          // Dismiss the visible notification: no second Undo may be queued.
          ScaffoldMessenger.of(
            field.tester.element(undoButton),
          ).hideCurrentSnackBar();
          await field.app.settle();
          expect(undoButton, findsNothing);
        }
        expect(
          echoed,
          isTrue,
          reason: 'the authoritative response must arrive during the write',
        );
      },
    );
  }

  _syncTest(
    'a network failure during background refresh is silent and the next hint recovers',
    (field, peer) async {
      field.pair(fresh: true);
      final states = field.record();
      final before = peer.reads;
      peer.rows.removeAt(0);
      peer.offline = true;
      await field.hint();
      expect(peer.reads, greaterThan(before));
      for (final state in states) {
        expect(state.news.map((e) => e.title), [_garden, _barn]);
        expect([state.totalUnread, state.newCount], [2, 1]);
        expect(state.all.single.isNew, isTrue);
      }
      field.pair(fresh: true);
      void noNotice() {
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(MaterialBanner), findsNothing);
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('Повторить'), findsNothing);
        expect(find.textContaining('connection reset'), findsNothing);
      }

      noNotice();
      peer.offline = false;
      await field.hint();
      field.pair(fresh: false);
      noNotice();
    },
  );
}

void _revocation() {
  for (final type in ['newRequest', 'closure', 'enoughHelp']) {
    _syncTest(
      'revocation removes $type from All including page two and the Overview preview',
      (field, peer) async {
        final cubit = field.dashboard;
        field.preview(7, type == 'newRequest' ? 3 : 1, [
          _garden,
          'Закрытый сад',
          'Дом 0',
        ]);
        expect(cubit.state.all.single.id, 'garden');
        await field.tapQueue(allEvents);
        final scroll = inSurface(eventsPanel, find.byType(Scrollable)).first;
        final position = field.tester.state<ScrollableState>(scroll).position;
        position.jumpTo(position.maxScrollExtent);
        await field.app.settle();
        expect(peer.cursors, contains(nextPage));
        expect(cubit.state.news.last.title, 'Забор');
        expect(eventText('Забор'), findsOneWidget);
        peer.rows.removeWhere(
          (e) => ['orchard', 'fence'].contains(e['beaconId']),
        );
        await field.hint();
        expect(pushedDashboard, findsOneWidget);
        expect(cubit.state.totalUnread, 5);
        expect(cubit.state.news.map((e) => e.title), [
          _garden,
          for (var i = 0; i < 4; i++) 'Дом $i',
        ]);
        expect(inSurface(eventsPanel, find.text('5')), findsOneWidget);
        void hidden() {
          for (final title in ['Закрытый сад', 'Забор']) {
            expect(
              find.textContaining(title, findRichText: true),
              findsNothing,
            );
          }
        }

        hidden();
        await field.app.goBack();
        field.preview(5, 1, [_garden, 'Дом 0', 'Дом 1']);
        hidden();
      },
      pageSize: 4,
      rows: [
        _pair().first,
        dashboardEvent('orchard', type: type, title: 'Закрытый сад'),
        for (var i = 0; i < 4; i++)
          dashboardEvent('house-$i', type: 'closure', title: 'Дом $i'),
        dashboardEvent('fence', type: type, title: 'Забор'),
      ],
    );
  }

  _syncTest('Retry cannot replay a failed dismissal after access is lost', (
    field,
    peer,
  ) async {
    peer.rejectWrite = true;
    await field.dismiss(1);
    final retry = find.text('Повторить');
    expect(retry, findsOneWidget);
    expect(peer.commands, [readOne]);
    peer.rejectWrite = false;
    peer.rows.removeLast();
    final states = field.record();
    await field.hint();
    if (retry.evaluate().isNotEmpty) await field.tapQueue(retry);
    expect(peer.commands, [readOne]);
    // The failed dismissal was visible until the successful snapshot.
    // From the first removal onwards no Retry may put it back, even briefly.
    final purged = states.skipWhile(
      (s) => s.news.any((e) => e.beaconId == 'barn'),
    );
    expect(purged, isNotEmpty);
    for (final state in purged) {
      expect(state.news.map((e) => e.title), [_garden]);
    }
    field.preview(1, 1, [_garden]);
    expect(find.textContaining(_barn, findRichText: true), findsNothing);
  });

  for (final mode in ['new Request', 'closure', 'mark all']) {
    final garden = mode == 'new Request';
    _syncTest('Undo after $mode revocation only reveals authorized events', (
      field,
      peer,
    ) async {
      final batch = mode == 'mark all';
      if (batch) {
        await field.tapQueue(markQueue);
      } else {
        await field.dismiss(garden ? 0 : 1);
      }
      expect(peer.commands, [if (batch) readAll else readOne]);
      expect(field.dashboard.state.canUndo, isTrue);
      expect(undoButton, findsOneWidget);
      final start = peer.reads;
      final states = field.record();
      final revoked = peer.rows.removeAt(garden ? 0 : 1);
      await field.hint();
      final refreshed = peer.reads > start;
      expect(field.dashboard.state.totalUnread, batch ? 0 : 1);
      if (batch) expect(undoButton, findsOneWidget);
      if (undoButton.evaluate().isNotEmpty) await field.tapQueue(undoButton);
      await field.app.settle();
      for (final state in [...states, field.dashboard.state]) {
        expect(
          state.news.map((e) => e.beaconId),
          isNot(contains(revoked['beaconId'])),
        );
        expect(
          state.news.map((e) => e.title),
          isNot(contains(revoked['title'])),
        );
        // The batch is empty while dismissed; once restored only garden counts.
        expect(state.totalUnread, batch && state.news.isEmpty ? 0 : 1);
      }
      if (batch) {
        final restored = field.dashboard.state;
        expect(restored.totalUnread, 1);
        expect(restored.newCount, 1);
        expect(restored.news.map((event) => event.beaconId), ['garden']);
        expect(eventText(_garden), findsOneWidget);
        expectMarkers(true);
        expect(restored.all.single.isNew, isTrue);
      }
      expect(field.dashboard.state.canUndo, isFalse);
      field.preview(1, garden ? 0 : 1, [if (garden) _barn else _garden]);
      expect(
        find.textContaining(garden ? _garden : _barn, findRichText: true),
        findsNothing,
      );
      expect(
        refreshed,
        isTrue,
        reason: 'authorization must be rechecked before Undo',
      );
    }, requests: garden ? [onMonday('tools', 'Инструменты')] : null);
  }
}

/// Additional devices authenticate independently against the very same peer.
/// Only token issuance uses the session cookie; subsequent requests carry
/// each device's own bearer, including simultaneous reads by the same viewer.
Future<({FieldDashboardCubit session, TestRealtimeSyncPort port})> _device(
  FieldJourney field,
  String id,
) async {
  final remote = RemoteApiService(const Env(), NoopRealtimeSocketFactory());
  final sync = buildTestRealtimeSync();
  final peer = field.app.peer;
  final cookie = peer.session;
  try {
    peer.session = id;
    await field.app.valueOf(() async {
      await remote.setSessionAuth();
      await remote.getAuthToken();
      await remote.bindRealtimeAccount(id);
      return null;
    });
  } finally {
    peer.session = cookie;
  }
  final get = GetIt.I
    ..pushNewScope()
    ..registerSingleton<RealtimeSyncPort>(sync.port)
    ..registerSingleton<RealtimeSyncCase>(sync.case_);
  try {
    final session = FieldDashboardCubit(
      dashboardCase: FieldDashboardCase(DashboardReadRepository(remote)),
      viewerId: id,
      initial: field.cubit.state.field,
      now: () => dashboardMonday,
    );
    addTearDown(remote.close);
    addTearDown(sync.port.dispose);
    await field.app.settle();
    return (session: session, port: sync.port);
  } finally {
    await get.popScope();
  }
}

void _devices() {
  _syncTest(
    'two devices converge on read and undo without disturbing another account',
    (field, peer) async {
      final reader = await _device(field, accountA.id);
      final other = await _device(field, accountB.id);
      // These cubits are outside the widget tree. Cancel their midnight
      // timers before Flutter checks pending timers, not in addTearDown.
      try {
        final observer = field.dashboard;
        final location = field.app.address;
        final graphLoads = field.server.fieldReads;
        int otherReads() =>
            peer.queries.where((q) => q.account == accountB.id).length;
        final unrelated = otherReads();
        expect(unrelated, greaterThan(0));
        void check(bool fresh) {
          expect(field.dashboard, same(observer));
          expect(field.app.address, location);
          expect(field.server.fieldReads, graphLoads);
          expect(otherReads(), unrelated);
          final b = other.session.state;
          expect(b.news.map((e) => e.title), ['Для Бориса']);
          expect([b.totalUnread, b.newCount], [1, 1]);
          final a = reader.session.state;
          expect(a.news.map((e) => e.title), [if (fresh) _garden, _barn]);
          expect([a.totalUnread, a.newCount], fresh ? [2, 1] : [1, 0]);
          field.pair(fresh: fresh);
        }

        check(true);
        for (final undo in [false, true]) {
          final saved = undo
              ? reader.session.undo()
              : reader.session.markRead('garden:newRequest');
          await field.app.settle();
          expect(await saved, isTrue);
          expect(peer.writes.last.account, accountA.id);
          reader.port.emitChange(_change(_global));
          await field.hint();
          check(undo);
        }
        expect(peer.commands, [readOne, undoRead]);
      } finally {
        await reader.session.close();
        await other.session.close();
      }
    },
  );
}

/// Watch from creation, not only after switchTo settles. A transient exposure
/// of A's snapshot is still a leak even if B's fetch quickly replaces it.
class _IncomingDashboard extends BlocObserver {
  final published = <FieldDashboard>[];

  @override
  void onCreate(BlocBase<dynamic> bloc) {
    super.onCreate(bloc);
    if (bloc is FieldDashboardCubit && bloc.viewerId == accountB.id) {
      published.add(bloc.state);
    }
  }

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    if (bloc is FieldDashboardCubit && bloc.viewerId == accountB.id) {
      published.add(change.nextState as FieldDashboard);
    }
  }
}

void _sessions() {
  for (final logout in [true, false]) {
    _syncTest(
      '${logout ? 'logout then sign-in' : 'direct account switch'} fences old queries, queued writes and Undo',
      (field, peer) async {
        final old = field.dashboard;
        await field.dismiss(1);
        expect(old.state.canUndo, isTrue);
        expect(undoButton, findsOneWidget);
        final held = peer.holdNext();
        final before = peer.reads;
        field.app.realtime.emitChange(_change(_global));
        await field.app.settle(rounds: 20);
        final outstanding = peer.reads > before;
        final write = peer.holdWrite = Completer<void>();
        final gardenKey = old.state.news
            .singleWhere((e) => e.beaconId == 'garden')
            .id;
        final booksKey = old.state.news
            .singleWhere((e) => e.beaconId == 'books')
            .id;
        expect(booksKey, isNot(gardenKey));
        unawaited(old.markRead(gardenKey));
        await field.app.settle(rounds: 2);
        expect(argument(peer.writes.last, 'eventKey'), gardenKey);
        unawaited(old.markRead(booksKey));
        await field.app.settle();
        expect(old.state.totalUnread, 0);
        expect(old.state.canUndo, isTrue);
        expect(undoButton, findsOneWidget);
        if (logout) {
          await field.app.signOut();
          expect(undoButton, findsNothing);
          expect(find.textContaining(_barn, findRichText: true), findsNothing);
        }
        field.server.parts['requests'] = [onMonday('private', 'Для Бориса')];
        final incoming = _IncomingDashboard();
        final observer = Bloc.observer;
        Bloc.observer = incoming;
        try {
          await field.app.switchTo(accountB);
        } finally {
          Bloc.observer = observer;
        }
        if (field.app.address != kPathConstellation) {
          await field.app.followLink(kPathConstellation);
        }
        await field.app.settle();
        final current = field.dashboard;
        expect(current, isNot(same(old)));
        expect(current.viewerId, accountB.id);
        void isolated(FieldDashboard state) {
          expect(state.news.map((e) => e.title), ['Для Бориса']);
          expect([state.totalUnread, state.newCount], [1, 1]);
          expect(state.canUndo, isFalse);
          expect(undoButton, findsNothing);
        }

        for (final state in incoming.published) {
          expect(state.canUndo, isFalse);
          expect(state.news.map((e) => e.beaconId), everyElement('private'));
          expect(state.all.map((e) => e.id), everyElement('private'));
        }
        isolated(current.state);
        final states = field.record();
        final start = peer.reads;
        expect(peer.queries.last.account, accountB.id);
        field.app.realtime.emitCatchUp(accountId: accountA.id);
        held.complete();
        write.complete();
        await field.app.settle(rounds: 30);
        await field.tester.pump(const Duration(seconds: 3));
        await field.app.settle();
        // The old session may drop its queued command or finish as A, but
        // must never borrow B's credentials for either write.
        expect(peer.writes.map((q) => q.account), everyElement(accountA.id));
        expect(
          peer.queries
              .take(before + (outstanding ? 1 : 0))
              .map((q) => q.account),
          everyElement(accountA.id),
        );
        expect(
          peer.queries
              .skip(before + (outstanding ? 1 : 0))
              .map((q) => q.account),
          everyElement(accountB.id),
        );
        expect(
          peer.reads,
          start,
          reason: 'wrong-account catch-up must not refresh B',
        );
        [...states, current.state].forEach(isolated);
        field.preview(1, 1, ['Для Бориса']);
        for (final title in [_garden, _barn, 'Книги']) {
          expect(find.textContaining(title, findRichText: true), findsNothing);
        }
        expect(
          outstanding,
          isTrue,
          reason: 'A must fetch on the original hint',
        );
      },
      rows: mixedEvents().take(3).toList(),
    );
  }
}
