import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../dashboard_fixture.dart';

void main() {
  fieldTest(
    'RU phone: wire starts appear in month; Back restores selected week and unread rows',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final calendar = find.byType(DashboardCalendar);
      final cubit = tester.element(calendar).read<FieldDashboardCubit>();
      cubit.selectDay(dashboardMonday);
      await field.app.settle();
      final month = find.descendant(of: calendar, matching: find.text('Месяц'));
      await tester.ensureVisible(month);
      await field.app.settle();
      await tester.tap(month);
      await field.app.settle();
      expect(find.text('Календарь'), findsOneWidget);
      await tester.tap(find.text('23'));
      await field.app.settle();
      expect(find.text('Субботник'), findsOneWidget);
      expect(find.textContaining('09:30'), findsOneWidget);
      expect(find.text('Без даты'), findsNothing);
      await tester.binding.handlePopRoute();
      await field.app.settle();
      expect(
        find.descendant(of: calendar, matching: find.text('Субботник')),
        findsOneWidget,
      );
      expect(find.text('18–24 сентября'), findsOneWidget);
      expect(cubit.state.news, hasLength(2));
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    arrange: (server) {
      server.parts = {
        'requests': [
          {
            ...fieldRequest('B-move', 'Субботник'),
            'startAt': DateTime(2028, 9, 23, 9, 30).toUtc().toIso8601String(),
            'helpOfferCount': 42,
          },
          fieldRequest(
            'B-other',
            'Без даты',
            endAt: DateTime(2028, 9, 23, 13).toUtc().toIso8601String(),
          ),
        ],
      };
    },
  );

  fieldTest(
    'Week and month agendas list a Request once on each day of its range',
    (field) async {
      await field.showOverview();
      final week = [
        for (var day = 11; day <= 15; day++)
          await _rowsOn(field, day, 'Сбор яблок'),
      ];
      await _openMonth(field);
      final month = [
        for (var day = 11; day <= 15; day++)
          await _rowsOn(field, day, 'Сбор яблок'),
      ];
      expect(
        {'week': week, 'month': month},
        {
          'week': [0, 1, 1, 1, 0],
          'month': [0, 1, 1, 1, 0],
        },
      );
      await field.choose(find.text('11'));
      await replaceDashboardHides(field.app, {'B-apples'});
      for (final day in [12, 13, 14]) {
        expect(_hasDateTint(field.tester, day), isFalse);
        expect(await _rowsOn(field, day, 'Сбор яблок'), 0);
      }
      await replaceDashboardHides(field.app, {});
      expect(_agendaRow('Сбор яблок'), findsOneWidget);
      await field.choose(find.text('11'));
      for (final day in [12, 13, 14]) {
        expect(_hasDateTint(field.tester, day), isTrue);
      }
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) => server.parts = {
      'requests': [
        dashboardRangeWire(
          'B-apples',
          'Сбор яблок',
          DateTime(2028, 9, 12, 10),
          DateTime(2028, 9, 14, 18),
        ),
      ],
    },
  );

  fieldTest(
    'Month pages list and highlight the covered dates on both sides of a month boundary',
    (field) async {
      await field.showOverview();
      await _openMonth(field);
      await field.choose(find.text('28'));
      final septemberTint = [
        for (final day in [29, 30]) _hasDateTint(field.tester, day),
      ];
      final septemberRows = [
        for (final day in [29, 30]) await _rowsOn(field, day, 'Уборка берега'),
      ];
      await field.choose(find.byTooltip('Следующий месяц'));
      await field.choose(find.text('4'));
      final octoberTint = [
        for (final day in [1, 2, 3]) _hasDateTint(field.tester, day),
      ];
      final octoberRows = [
        for (final day in [1, 2, 3]) await _rowsOn(field, day, 'Уборка берега'),
      ];
      expect(
        [septemberTint, septemberRows, octoberTint, octoberRows],
        [
          [false, true],
          [0, 1],
          [true, true, false],
          [1, 1, 0],
        ],
      );
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) => server.parts = {
      'requests': [
        dashboardRangeWire(
          'B-shore',
          'Уборка берега',
          DateTime(2028, 9, 30, 10),
          DateTime(2028, 10, 2, 18),
        ),
      ],
    },
  );

  fieldTest(
    'Month agenda uses local dates and includes even an end at midnight',
    (field) async {
      await field.showOverview();
      await _openMonth(field);
      final rows = <(int, int)>[];
      for (var day = 11; day <= 15; day++) {
        final overnight = await _rowsOn(field, day, 'Ночной дозор');
        rows.add((overnight, _agendaRow('Ремонт тропы').evaluate().length));
      }
      expect(rows, [(0, 0), (1, 1), (1, 1), (0, 1), (0, 0)]);
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) => server.parts = {
      'requests': [
        dashboardRangeWire(
          'B-watch',
          'Ночной дозор',
          DateTime(2028, 9, 12, 23, 30),
          DateTime(2028, 9, 13, 0, 30),
        ),
        dashboardRangeWire(
          'B-trail',
          'Ремонт тропы',
          DateTime(2028, 9, 12),
          DateTime(2028, 9, 14),
        ),
      ],
    },
  );

  fieldTest(
    'Week and month agendas omit a Request that has enough help, including today',
    (field) async {
      await field.showOverview();
      final week = [
        for (final day in [11, 12, 13]) await _rowsOn(field, day, 'Сбор книг'),
      ];
      await _openMonth(field);
      final month = [
        for (final day in [11, 12, 13]) await _rowsOn(field, day, 'Сбор книг'),
      ];
      expect(
        [week, month],
        [
          [0, 0, 0],
          [0, 0, 0],
        ],
      );
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    before: (_) => useDashboardMondayClock(),
    arrange: (server) => server.parts = {
      'requests': [
        dashboardRangeWire(
          'B-books',
          'Сбор книг',
          DateTime(2028, 9, 11, 10),
          DateTime(2028, 9, 13, 18),
          status: 8,
        ),
      ],
    },
  );
}

Finder _agendaRow(String title) => find.descendant(
  of: find.byType(CalendarAgenda),
  matching: find.text(title),
);

Future<void> _openMonth(FieldJourney field) async {
  await field.choose(find.text('Месяц'));
  expect(find.text('Календарь'), findsOneWidget);
}

Future<int> _rowsOn(FieldJourney field, int day, String title) async {
  await field.choose(find.text('$day'));
  return _agendaRow(title).evaluate().length;
}

bool _hasDateTint(WidgetTester tester, int day) {
  final number = find.text('$day');
  final tile = find.ancestor(of: number, matching: find.byType(Ink)).first;
  final fill = (tester.widget<Ink>(tile).decoration! as BoxDecoration).color;
  return fill == tester.element(number).tt.selection;
}
