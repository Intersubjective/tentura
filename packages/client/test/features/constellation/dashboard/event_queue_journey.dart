import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_days.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../support/fake_app_navigator.dart';
import '../../../support/field_journey.dart';
import '../../../support/field_search_wire.dart';
import '../../../support/statement_app_harness.dart';
import 'dashboard_fixture.dart';
import 'dashboard_server_fixture.dart';
import 'news/news_expectations.dart';

export 'dashboard_server_fixture.dart';

const queueWide = Size(1440, 900);
const queuePhone = Size(375, 667);
const longTitle =
    'Помогите перевезти саженцы из питомника в общественный сад за рекой до первых заморозков';
const readOne = 'dashboardEventRead';
const readAll = 'dashboardEventsReadAll';
const openRequest = 'dashboardRequestOpen';
const undoRead = 'dashboardReadUndo';
const nextPage = 'after+/opaque:page-2';

List<WireRow> mixedEvents({String? firstTitle}) => [
  dashboardEvent('garden', title: firstTitle ?? 'Сад'),
  dashboardEvent('barn', type: 'closure', title: 'Сарай'),
  dashboardEvent('books', type: 'enoughHelp', title: 'Книги'),
  dashboardEvent('trees', title: 'Деревья'),
  dashboardEvent('tools', title: 'Инструменты'),
];

List<WireRow> pairedEvents() => [
  dashboardEvent('garden', title: 'Сад'),
  dashboardEvent('garden', type: 'enoughHelp', title: 'Сад'),
];

WireRow onMonday(String id, String title) => {
  ...fieldRequest(id, title),
  'startAt': dashboardMonday.toUtc().toIso8601String(),
};

/// The peer freezes membership at each selection and issues a receipt only
/// for keys actually changed. A fresh query is capped even after a write.
class QueuePeer {
  QueuePeer(this.rows, this.pageSize);
  final List<WireRow> rows;
  final int pageSize;
  final writes = <PeerRequest>[];
  final cursors = <Object?>[];
  final _scopes = <String, List<WireRow>>{};
  final _receipts = <String, Set<Object?>>{};
  final _read = <Object?>{};
  Completer<void>? holdWrite;
  Completer<void>? holdPage;
  bool rejectWrite = false;
  bool rejectPage = false;
  // Only a delivered snapshot changes the selection available to the client.
  late String lastSelection;
  Iterable<String> get commands => writes.map((w) => w.field.name.value);

  void install(StatementApp app) {
    useDashboardMondayClock();
    app.peer.answer('dashboardEvents', (request) async {
      final cursor = argument(request, 'continuation');
      if (cursor != null) {
        cursors.add(cursor);
        await holdPage?.future;
        if (rejectPage || cursor != nextPage) throw const PeerRejection(1002);
      }
      final unread = rows.where((e) => !_read.contains(e['key'])).toList();
      lastSelection = 'scope:+/${_receipts.length}:${rows.length}';
      _scopes[lastSelection] = unread;
      final fresh = unread.where((e) => e['type'] == 'newRequest');
      final displayed =
          argument(request, 'displayedRequestIds') as List? ?? const [];
      return snapshot(
        (cursor == null ? unread.take(pageSize) : unread.skip(pageSize))
            .toList(),
        scope: lastSelection,
        total: unread.length,
        open: fresh.length,
        badges: [
          for (final e in fresh)
            if (displayed.contains(e['beaconId'])) e['beaconId']! as String,
        ],
        continuation: cursor == null && unread.length > pageSize
            ? nextPage
            : null,
      );
    });
    for (final name in [readOne, readAll, openRequest, undoRead]) {
      app.peer.answer(name, (request) async {
        writes.add(request);
        final reject = rejectWrite;
        await holdWrite?.future;
        if (reject) throw const PeerRejection(1002);
        final receipt = 'receipt+/${writes.length}';
        final delta = {
          if (name == readOne) argument(request, 'eventKey'),
          for (final e
              in _scopes[argument(request, 'selection')] ?? const <WireRow>[])
            if (name == readAll ||
                e['beaconId'] == argument(request, 'beaconId'))
              e['key'],
        }.difference(_read);
        _receipts[receipt] = delta;
        _read.addAll(delta);
        if (name == undoRead) {
          _read.removeAll(_receipts[argument(request, 'receipt')] ?? const {});
        }
        return readResult(receipt, _receipts.length);
      });
    }
  }
}

void queueTest(
  String description,
  Future<void> Function(FieldJourney, QueuePeer) check, {
  required List<WireRow> rows,
  List<WireRow>? requests,
  Size window = queueWide,
  int pageSize = 150,
  void Function(FieldSearchServer)? arrange,
}) {
  final peer = QueuePeer(rows, pageSize);
  fieldTest(
    'Server event queue: $description',
    (field) async {
      try {
        await check(field, peer);
      } finally {
        for (final gate in [peer.holdPage, peer.holdWrite]) {
          if (gate != null && !gate.isCompleted) gate.complete();
        }
      }
    },
    before: peer.install,
    startInOverview: true,
    locale: const Locale('ru'),
    window: window,
    textScale: window == queuePhone ? 1.3 : 1,
    arrange:
        arrange ??
        (server) => server.parts = {
          'requestsCapped': false,
          'requests':
              requests ??
              [
                for (final row in rows)
                  if (row['type'] == 'newRequest')
                    onMonday(
                      row['beaconId']! as String,
                      row['title']! as String,
                    ),
              ],
        },
  );
}

Finder get pushedDashboard => find.byType(FieldDashboardScreen);
Finder get eventsPanel => inSurface(
  pushedDashboard.evaluate().isNotEmpty
      ? pushedDashboard
      : find.byType(FieldOverview),
  find.byType(DashboardNews),
);
Finder get eventRows => inSurface(eventsPanel, find.byType(DashboardNewsRow));
Finder get markQueue => inSurface(eventsPanel, find.byIcon(Icons.done_all));
Finder get allEvents => inSurface(eventsPanel, find.text('Все'));
Finder get undoButton => find.text('Отменить');
Finder eventText(String title) =>
    inSurface(eventRows, find.text(title, findRichText: true));
Finder crossAt(int index) =>
    inSurface(eventRows.at(index), find.byType(TenturaDismissButton));
Finder get newBadge =>
    inSurface(find.byType(DashboardNetwork), find.textContaining('Новых:'));

void expectMarkers(bool fresh) {
  final matcher = fresh ? findsOneWidget : findsNothing;
  expect(inSurface(find.byType(DashboardNetwork), find.text('Новое')), matcher);
  final days = find.byType(CalendarDays);
  expect(inSurface(days, find.byType(TenturaUnreadDot)), matcher);
  expect(
    inSurface(
      days,
      find.bySemanticsLabel(RegExp('В этот день есть новые запросы')),
    ),
    matcher,
  );
}

extension QueueActions on FieldJourney {
  FieldDashboardCubit get dashboard =>
      tester.element(find.byType(FieldOverview)).read<FieldDashboardCubit>();

  void preview(int count, int fresh, List<String> titles) {
    expect(eventsPanel, count == 0 ? findsNothing : findsOneWidget);
    if (count > 0) {
      expect(inSurface(eventsPanel, find.text('$count')), findsOneWidget);
      expect(eventRows, findsNWidgets(titles.length));
      for (final (i, title) in titles.indexed) {
        expect(
          inSurface(eventRows.at(i), find.text(title, findRichText: true)),
          findsOneWidget,
        );
      }
    }
    expect(newBadge, fresh == 0 ? findsNothing : findsOneWidget);
    if (fresh > 0) expect(find.text('Новых: $fresh'), findsOneWidget);
    expect(dashboard.state.totalUnread, count);
    expect(dashboard.state.newCount, fresh);
  }

  Future<void> tapQueue(Finder target, {bool twice = false}) async {
    await bring(target);
    await tester.tap(target);
    if (twice) await tester.tap(target);
    await app.settle(rounds: 8);
  }

  Future<void> dismiss(int index) async {
    if (!eventRowsUsePhoneDismiss(tester)) return tapQueue(crossAt(index));
    final grip = eventRows.at(index);
    await bring(grip);
    await tester.drag(grip, const Offset(-140, 0));
    await app.settle(rounds: 8);
  }

  Future<void> refreshQueue() async {
    final before = server.fieldReads;
    final load = cubit.load();
    await app.until('Field refresh', () => server.fieldReads > before);
    await load;
    await app.settle();
  }

  Future<void> openDetails(
    Finder target,
    String id,
    QueuePeer peer, {
    bool twice = false,
  }) async {
    final nav = FakeAppNavigator();
    final get = GetIt.I
      ..pushNewScope()
      ..registerSingleton<AppNavigator>(nav);
    final scope = peer.lastSelection;
    final before = peer.writes.length;
    try {
      await tapQueue(target, twice: twice);
      expect(nav.named('openBeacon').map((i) => i.args['id']), [id]);
      expect(peer.commands.skip(before), [openRequest]);
      expect(argument(peer.writes.last, 'beaconId'), id);
      expect(argument(peer.writes.last, 'selection'), scope);
      expect(undoButton, findsNothing);
    } finally {
      await get.popScope();
    }
  }
}
