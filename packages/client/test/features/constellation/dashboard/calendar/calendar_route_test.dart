import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
