import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../../../../support/statement_app_harness.dart';
import '../../fixtures/field_viewer_session.dart';
import '../dashboard_fixture.dart';
import '../event_queue_journey.dart';
import '../news/news_expectations.dart';

void main() {
  _pairedEvents();
  testWidgets(
    'RU phone: the Requests section keeps card details and capped counts',
    (tester) async {
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponse: () {
          final response = dashboardWire();
          final data = response['constellationField'] as Map<String, dynamic>;
          final request =
              (data['requests'] as List).single as Map<String, dynamic>;
          request['helpOfferCount'] = 731;
          return response;
        },
      );
      await session.run(() async {
        final section = find.byType(DashboardNetwork);
        Finder inNetwork(Finder match) =>
            find.descendant(of: section, matching: match);
        for (final label in [
          'Запросы',
          'Все 1+',
          'Новых: 1',
          'Need tools',
          'Ann',
          'автор',
          'Orchard',
          'Новое',
        ]) {
          expect(inNetwork(find.text(label)), findsOneWidget);
        }
        expect(inNetwork(find.text('В моей сети')), findsNothing);
        expect(inNetwork(find.textContaining('00:00')), findsOneWidget);
        expect(inNetwork(find.textContaining('731')), findsNothing);
        expect(tester.takeException(), isNull);
      }, compact: true);
    },
  );

  for (final (language, title, oldTitle, chip, all, fresh) in [
    ('ru', 'Запросы', 'В моей сети', 'Новое', 'Все 1+', 'Новых: 1'),
    ('en', 'Requests', 'In my network', 'New', 'All 1+', '1 new'),
  ]) {
    fieldTest(
      '$language Overview and All use the Requests heading without renaming the new chip',
      (field) async {
        await field.showOverview();
        final tester = field.tester;
        final network = find.byType(DashboardNetwork);
        Finder inNetwork(Finder match) =>
            find.descendant(of: network, matching: match);
        final previewTitles = (
          current: inNetwork(find.text(title)).evaluate().length,
          old: inNetwork(find.text(oldTitle)).evaluate().length,
        );
        final newChip = find.descendant(
          of: inNetwork(find.byType(TenturaStatusPill)),
          matching: find.text(chip),
        );
        expect(newChip, findsOneWidget);
        expect(inNetwork(find.text(fresh)), findsOneWidget);
        final allAction = inNetwork(find.text(all));
        await tester.ensureVisible(allAction);
        await field.app.settle();
        await tester.tap(allAction);
        const path = '/home/constellation/overview/network';
        await field.app.until(
          'the Requests list opens',
          () => field.app.address == path,
        );
        await field.app.settle();
        final topBar = find.descendant(
          of: find.byType(FieldDashboardScreen),
          matching: find.byType(TenturaTopBar),
        );
        expect(
          find.descendant(of: topBar, matching: find.text(title)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: topBar, matching: find.text(oldTitle)),
          findsNothing,
        );
        expect(previewTitles, (current: 1, old: 0));
      },
      locale: Locale(language),
      window: const Size(375, 667),
      arrange: (server) {
        server.parts =
            dashboardWire(
                  viewerId: accountA.id,
                  authorId: 'ann',
                )['constellationField']
                as Map<String, dynamic>;
      },
    );
  }

  fieldTest(
    'RU phone: the viewer’s admitted helpers reach the card, day and All',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final network = find.byType(DashboardNetwork);
      final cubit = tester.element(network).read<FieldDashboardCubit>();
      cubit.selectDay(dashboardMonday);
      await field.app.settle();
      const line = 'Илья и ещё 3 участвуют';
      expect(
        find.descendant(of: network, matching: find.text(line)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(CalendarAgenda),
          matching: find.text(line),
        ),
        findsOneWidget,
      );
      final all = find.text('Все 4');
      await tester.ensureVisible(all);
      await field.app.settle();
      await tester.tap(all);
      await field.app.settle();
      expect(find.text(line), findsOneWidget);
      expect(find.text('София участвует'), findsOneWidget);
      expect(find.textContaining('731'), findsNothing);
      expect(find.text('Илья и Аня участвуют'), findsOneWidget);
      expect(find.textContaining('участву'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    arrange: (server) {
      Map<String, dynamic> helpers(int total, List<String> names) => {
        '__typename': 'v2_ConstellationAdmittedHelpers',
        'total': total,
        'people': [
          for (final name in names)
            {
              '__typename': 'v2_BeaconHierarchyOwnerSummary',
              'id': 'id-$name',
              'displayName': name,
              'avatarImageId': null,
            },
        ],
      };
      server.parts = {
        'requests': [
          {
            ...fieldRequest('B-move', 'Субботник'),
            'startAt': dashboardMonday.toUtc().toIso8601String(),
            'admittedHelpers': helpers(4, ['Илья', 'Катя', 'Нина']),
          },
          {
            ...fieldRequest('B-one', 'Сад'),
            'admittedHelpers': helpers(1, ['София']),
          },
          {
            ...fieldRequest('B-pair', 'Парк'),
            'admittedHelpers': helpers(2, ['Илья', 'Аня']),
          },
          {
            ...fieldRequest('B-none', 'Лес'),
            'admittedHelpers': null,
            'helpOfferCount': 731,
          },
        ],
      };
    },
  );

  fieldTest(
    'All, filter, scroll, Back and reopen retain the Field session',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final section = find.byType(DashboardNetwork);
      final cubit = tester.element(section).read<FieldDashboardCubit>();
      final page = find.byType(FieldDashboardScreen);
      final all = find.text('Все 24');
      await tester.tap(find.byTooltip('Следующий запрос'));
      await field.app.settle();
      expect(cubit.state.cardIndex, 1);
      Future<void> openList() async {
        await tester.tap(all);
        await field.app.until('network page', () => page.evaluate().isNotEmpty);
        await field.app.settle();
      }

      await openList();
      await tester.tap(find.text('На неделе'));
      await field.app.settle();
      expect(cubit.state.filter, DashboardFilter.week);
      final row = find.text('Move 0');
      await tester.drag(row, const Offset(0, -450));
      await field.app.settle();
      final visible = find.text('Move 10').hitTestable();
      final y = tester.getTopLeft(visible).dy;
      expect(row.hitTestable(), findsNothing);
      await tester.tap(find.byType(BackButton));
      await field.app.settle();
      expect(page, findsNothing);
      // The selected day can also list this Request in the calendar.
      expect(
        find
            .descendant(of: section, matching: find.text('Move 1'))
            .hitTestable(),
        findsOneWidget,
      );
      await openList();
      expect(cubit.state.filter, DashboardFilter.week);
      expect(tester.getTopLeft(visible).dy, closeTo(y, 1));
      expect(cubit.state.news, hasLength(24));
    },
    locale: const Locale('ru'),
    window: const Size(1440, 900),
    arrange: (server) {
      final now = DateTime.now();
      server.parts = {
        'requests': [
          for (var i = 0; i < 24; i++)
            {
              ...fieldRequest('request-$i', 'Move $i'),
              'startAt': DateTime(
                now.year,
                now.month,
                now.day,
                i,
              ).toUtc().toIso8601String(),
            },
        ],
      };
    },
  );

  fieldTest(
    'Week and weekend chips count each overlapping Request once',
    (field) async {
      await field.showOverview();
      await field.choose(find.text('Все 2'));
      expect(_networkPage, findsOneWidget);
      final week = await _readFilter(field, 'На неделе');
      final weekend = await _readFilter(field, 'В выходные');
      expect(week['count'], '2');
      expect(week['rows'], unorderedEquals(['Чиним тропу', 'Уборка парка']));
      expect(weekend, {
        'count': '1',
        'rows': ['Уборка парка'],
      });
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) => server.parts = {
      'requests': [
        dashboardRangeWire(
          'B-park',
          'Уборка парка',
          DateTime(2028, 9, 15, 10),
          DateTime(2028, 9, 17, 18),
        ),
        dashboardRangeWire(
          'B-path',
          'Чиним тропу',
          DateTime(2028, 9, 12, 10),
          DateTime(2028, 9, 14, 18),
        ),
      ],
    },
  );

  const enoughId = 'B-books';
  const enoughTitle = 'Сбор книг';
  const openTitle = 'Посадка деревьев';
  fieldTest(
    'Enough help removes only calendar membership, not the carousel, open list, news or search',
    (field) async {
      await field.showOverview();
      final network = find.byType(DashboardNetwork);
      final news = find.byType(DashboardNews);
      Finder inSection(Finder section, String text) =>
          find.descendant(of: section, matching: find.text(text));
      final card = inSection(network, enoughTitle);
      await field.tester.ensureVisible(card);
      await field.app.settle();
      expect(card.hitTestable(), findsOneWidget);
      final newsEntry = inSection(news, enoughTitle);
      await field.tester.ensureVisible(newsEntry);
      await field.app.settle();
      expect(newsEntry.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: news,
          matching: find.descendant(
            of: find.byType(TenturaCountBadge),
            matching: find.text('2'),
          ),
        ),
        findsOneWidget,
      );
      expect(inSection(network, 'Новых: 1'), findsOneWidget);
      final agendaEnough = inSection(
        find.byType(CalendarAgenda),
        enoughTitle,
      ).evaluate().length;
      final agendaOpen = inSection(
        find.byType(CalendarAgenda),
        openTitle,
      ).evaluate().length;

      await field.choose(inSection(network, 'Все 2'));
      expect(_networkPage, findsOneWidget);
      final open = await _readFilter(field, 'Открыто');
      expect(open['count'], '2');
      expect(open['rows'], unorderedEquals([enoughTitle, openTitle]));
      final week = await _readFilter(field, 'На неделе');
      final weekend = await _readFilter(field, 'В выходные');
      await field.app.goBack();
      await field.search(enoughTitle);
      final result = searchRow(FieldItem.request, enoughId);
      await field.bring(result);
      expect(
        find.descendant(
          of: result,
          matching: find.text(enoughTitle, findRichText: true),
        ),
        findsOneWidget,
      );

      expect(
        {
          'agenda': [agendaEnough, agendaOpen],
          'week': week,
          'weekend': weekend,
        },
        {
          'agenda': [0, 1],
          for (final period in ['week', 'weekend'])
            period: {
              'count': '1',
              'rows': [openTitle],
            },
        },
      );
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) {
      final end = DateTime(2028, 9, 17, 18);
      server
        ..parts = {
          'requests': [
            dashboardRangeWire(
              enoughId,
              enoughTitle,
              dashboardMonday,
              end,
              status: 8,
            ),
            dashboardRangeWire('B-trees', openTitle, dashboardMonday, end),
          ],
        }
        ..answer(
          enoughTitle,
          () => searchAnswer(
            requests: [
              {...searchRequest(enoughId, enoughTitle), 'status': 8},
            ],
          ),
        );
    },
  );
}

Finder get _networkPage => find.descendant(
  of: find.byType(FieldDashboardScreen),
  matching: find.byType(DashboardNetwork),
);

Future<Map<String, Object?>> _readFilter(
  FieldJourney field,
  String label,
) async {
  final chip = find.ancestor(
    of: find.text(label),
    matching: find.byType(ChoiceChip),
  );
  await field.choose(find.text(label));
  final count = field.tester
      .widget<Text>(
        find.descendant(
          of: chip,
          matching: find.textContaining(RegExp(r'^\d+\+?$')),
        ),
      )
      .data;
  final rows = find.descendant(
    of: _networkPage,
    matching: find.byType(TenturaListRow),
  );
  return {
    'count': count,
    'rows': field.tester
        .widgetList<TenturaListRow>(rows)
        .map((row) => (row.title as Text).data)
        .toList(),
  };
}

void _pairedEvents() {
  for (final size in [queueWide, queuePhone]) {
    for (final removeNew in [true, false]) {
      queueTest(
        '${size == queuePhone ? 'swipe' : 'X'} reads just ${removeNew ? 'newRequest' : 'enoughHelp'}; opening the other row reads the Request',
        (field, peer) async {
          field.preview(2, 1, ['Сад', 'Сад']);
          await field.tapQueue(find.text('12'));
          expectMarkers(true);
          final index = removeNew ? 0 : 1;
          final key = peer.rows[index]['key'];
          await field.dismiss(index);
          expect(peer.commands, [readOne]);
          expect(argument(peer.writes.single, 'eventKey'), key);
          field.preview(1, removeNew ? 0 : 1, ['Сад']);
          // Both rows have the same title. The accessible event type tells
          // the reader which transition is still unread.
          final remaining = removeNew ? 'Достаточно помощи' : 'Новый запрос';
          expect(
            inSurface(eventRows, find.bySemanticsLabel(RegExp(remaining))),
            findsOneWidget,
          );
          expectMarkers(!removeNew);
          // Let the first gesture's Undo expire before opening details.
          await field.tester.pump(const Duration(seconds: 7));
          await field.app.settle();
          await field.openDetails(eventText('Сад'), 'garden', peer);
          field.preview(0, 0, []);
          expectMarkers(false);
        },
        rows: pairedEvents(),
        window: size,
      );
    }
  }
}
