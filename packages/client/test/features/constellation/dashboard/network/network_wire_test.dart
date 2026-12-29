import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../../fixtures/field_viewer_session.dart';
import '../dashboard_fixture.dart';

void main() {
  testWidgets(
    'RU 375×667: the real Field renders request details, never offer counts',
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
          'В моей сети',
          'Все 1+',
          'Новых: 1+',
          'Need tools',
          'Ann',
          'автор',
          'Orchard',
          'Новое',
        ]) {
          expect(inNetwork(find.text(label)), findsOneWidget);
        }
        expect(inNetwork(find.textContaining('00:00')), findsOneWidget);
        expect(inNetwork(find.textContaining('731')), findsNothing);
        expect(tester.takeException(), isNull);
      }, compact: true);
    },
  );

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
}
