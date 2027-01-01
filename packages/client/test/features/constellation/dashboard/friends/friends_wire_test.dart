import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../results/results_wire.dart';
import 'friends_wire.dart';

void main() {
  for (final count in [0, 1, 2, 8]) {
    final wire = FriendsWire(count);
    fieldTest(
      'RU preview: $count friends independently of open projection',
      (field) async {
        await field.app.settle();
        expect(wire.calls, 1);
        if (count == 0) {
          expect(friends, findsNothing);
          return;
        }
        final t = field.tester;
        expect(find.text('Активность друзей'), findsOneWidget);
        expect(
          find.descendant(of: friends, matching: find.byType(TenturaListRow)),
          findsNWidgets(count.clamp(0, 3)),
        );
        expect(find.text('Автор участия 0'), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, 'Ещё 3 запроса'),
          findsOneWidget,
        );
        if (count > 1) expect(find.text('Ещё 1 запрос'), findsOneWidget);
        if (count > 2) {
          expect(find.text(wire.longName), findsOneWidget);
          expect(find.text('Ещё 5 запросов'), findsOneWidget);
          expect(find.text('Друг 3'), findsNothing);
        }
        final calendar = find.byType(DashboardCalendar);
        expect(
          t.getTopLeft(friends).dy,
          greaterThan(t.getBottomLeft(calendar).dy),
        );
        expect(
          t.getTopLeft(results).dy,
          greaterThan(t.getBottomLeft(friends).dy),
        );
        t.view.physicalSize = desktop;
        await field.app.settle();
        expect(
          t.getTopLeft(friends).dy,
          greaterThan(t.getBottomLeft(calendar).dy),
        );
        expect(
          t.getTopLeft(friends).dx,
          greaterThan(t.getTopRight(results).dx),
        );
        expect(wire.calls, 1);
        expect(t.takeException(), isNull);
      },
      before: wire.install,
      arrange: noOpen,
      window: phone,
      locale: const Locale('ru'),
      textScale: 1.3,
      startInOverview: true,
    );
  }
  final wire = FriendsWire(8)..failed = true;
  fieldTest(
    'retry, calendar and friend detail leave group order stable; stale page cannot restore names',
    (field) async {
      await field.app.settle();
      final cubit = dashboard(field);
      expect(cubit.state.news, hasLength(3));
      wire.failed = false;
      await press(field, find.text('Retry'));
      final snapshot = cubit.state.friends.items;
      expect(snapshot.map((p) => p.person.id), [
        'person0',
        'person1',
        'person2',
      ]);
      cubit.selectDay(DateTime(2028, 9, 23));
      await field.app.settle();
      final nav = FakeAppNavigator();
      final get = GetIt.I
        ..pushNewScope()
        ..registerSingleton<AppNavigator>(nav);
      try {
        await press(
          field,
          find.descendant(
            of: find.byType(DashboardCalendar),
            matching: find.text('Agenda'),
          ),
        );
        expect(nav.named('openBeacon').single.args['id'], 'B-0');
        expect(cubit.state.news, hasLength(2));
        expect(cubit.state.friends.items, same(snapshot));
        await press(field, find.text('Название 1'));
        expect(nav.named('openBeacon').last.args['id'], 'B-1');
        expect(cubit.state.friends.items, same(snapshot));
        expect(cubit.state.news, hasLength(2));
      } finally {
        await get.popScope();
      }
      final late = wire.latePage = Completer<Object?>();
      await field.app.begin(cubit.moreFriends);
      await field.app.settle();
      expect(cubit.state.friends.loading, isTrue);
      wire.count = 0;
      await field.app.valueOf(cubit.refreshFriends);
      late.complete({
        '__typename': 'v2_DashboardFriendsPage',
        'people': [wire.person(3)],
        'continuation': null,
      });
      await field.app.settle();
      expect(friends, findsNothing);
      expect(cubit.state.friends.items, isEmpty);
      expect(cubit.state.news, hasLength(2));
    },
    before: wire.install,
    arrange: (server) {
      server.parts = {
        'requests': [
          {
            ...fieldRequest('B-0', 'Agenda'),
            'startAt': DateTime(2028, 9, 23, 9, 30).toUtc().toIso8601String(),
          },
        ],
      };
    },
    window: desktop,
    startInOverview: true,
  );
}
