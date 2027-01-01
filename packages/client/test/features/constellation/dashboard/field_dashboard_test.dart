import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/entity/field_dashboard.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'dashboard_fixture.dart';

void main() {
  test(
    'hidden ranges leave every calendar day, queue and carousel before counting',
    () async {
      final marks = DashboardMemoryStore();
      final range = dashboardRequest(
        'range',
        start: dashboardMonday,
      ).copyWith(endAt: DateTime(2028, 9, 16));
      final state = FieldDashboardCase(marks).project(
        field: dashboardField(
          capped: true,
          requests: [
            range,
            dashboardRequest('read'),
          ],
        ),
        today: dashboardMonday,
        selectedDay: dashboardMonday,
        hiddenRequestIds: {'range'},
        snapshot: await marks.fetch(
          displayed: [
            DashboardEntry(request: range, author: null, isNew: true),
          ],
        ),
        cardIndex: 1,
      );
      expect(state.newCount, 0);
      expect(state.news, isEmpty);
      expect(state.carousel.single.id, 'read');
      expect(state.cardIndex, 0);
      expect(state.filtered(DashboardFilter.week), isEmpty);
      expect(state.eventCount, '0');
      for (final day in state.week) {
        expect(state.onDay(day), isEmpty);
      }
      expect(marks.accounts, isEmpty);
    },
  );
  test(
    'Calendar ranges and current-week filters stay chronological when browsing another week',
    () async {
      final cubit = dashboardCubit(
        field: dashboardField(
          requests: [
            dashboardRequest(
              'late',
              start: DateTime(2028, 9, 17, 23, 59).toUtc(),
            ).copyWith(endAt: DateTime(2028, 9, 22)),
            dashboardRequest('early', start: DateTime(2028, 9, 16).toUtc()),
            dashboardRequest('first', start: dashboardMonday),
            dashboardRequest('previous', start: DateTime(2028, 9, 10, 23, 59)),
            dashboardRequest('next', start: DateTime(2028, 9, 18)),
            dashboardRequest('none').copyWith(deadlineDate: dashboardMonday),
          ],
        ),
      );
      addTearDown(cubit.close);
      await cubit.ready;
      cubit
        ..selectDay(DateTime(2028, 9, 17, 19))
        ..shiftWeek(1);
      final s = cubit.state;
      expect(s.selectedDay, DateTime(2028, 9, 24));
      expect(s.week.first, DateTime(2028, 9, 18));
      expect(s.filtered(DashboardFilter.week).map((e) => e.id), [
        'first',
        'early',
        'late',
      ]);
      expect(s.filtered(DashboardFilter.weekend).map((e) => e.id), [
        'early',
        'late',
      ]);
      expect(s.all.last.id, 'none');
      expect(s.onDay(dashboardMonday).single.id, 'first');
      expect(s.onDay(s.week.first).map((e) => e.id), ['late', 'next']);
    },
  );
  test(
    'Current-week filters include overlapping ranges once and exclude undated Requests',
    () async {
      final friday = dashboardRequest(
        'fri-sun',
        start: DateTime(2028, 9, 15, 10),
      ).copyWith(endAt: DateTime(2028, 9, 17, 18));
      final tuesday = dashboardRequest(
        'tue-thu',
        start: DateTime(2028, 9, 12, 10),
      ).copyWith(endAt: DateTime(2028, 9, 14, 18));
      final earlier = dashboardRequest(
        'sat-tue',
        start: DateTime(2028, 9, 9, 10),
      ).copyWith(endAt: DateTime(2028, 9, 12, 18));
      final cubit = dashboardCubit();
      addTearDown(cubit.close);
      await cubit.ready;
      final results = <String, Object>{};
      for (final request in [friday, tuesday, earlier]) {
        cubit.replaceField(dashboardField(requests: [request]));
        final state = cubit.state;
        results[request.id] = [
          state.filtered(DashboardFilter.week).map((e) => e.id).toList(),
          state.filtered(DashboardFilter.weekend).map((e) => e.id).toList(),
          [
            for (var day = 11; day <= 17; day++)
              state.onDay(DateTime(2028, 9, day)).map((e) => e.id).toList(),
          ],
        ];
      }
      cubit.replaceField(
        dashboardField(
          requests: [
            dashboardRequest(
              'start-only',
              start: DateTime(2028, 9, 16, 23).toUtc(),
            ),
            dashboardRequest('end-only').copyWith(endAt: DateTime(2028, 9, 17)),
            dashboardRequest(
              'deadline-only',
            ).copyWith(deadlineDate: DateTime(2028, 9, 17)),
            dashboardRequest(
              'reversed',
              start: DateTime(2028, 9, 19, 10),
            ).copyWith(endAt: DateTime(2028, 9, 15)),
          ],
        ),
      );
      final state = cubit.state;
      results['without a valid range'] = [
        state.filtered(DashboardFilter.week).map((e) => e.id).toList(),
        state.filtered(DashboardFilter.weekend).map((e) => e.id).toList(),
        [
          for (var day = 11; day <= 20; day++)
            state.onDay(DateTime(2028, 9, day)).map((e) => e.id).toList(),
        ],
      ];
      expect(results, {
        'fri-sun': [
          ['fri-sun'],
          ['fri-sun'],
          [
            <String>[],
            <String>[],
            <String>[],
            <String>[],
            ['fri-sun'],
            ['fri-sun'],
            ['fri-sun'],
          ],
        ],
        'tue-thu': [
          ['tue-thu'],
          <String>[],
          [
            <String>[],
            ['tue-thu'],
            ['tue-thu'],
            ['tue-thu'],
            <String>[],
            <String>[],
            <String>[],
          ],
        ],
        'sat-tue': [
          ['sat-tue'],
          <String>[],
          [
            ['sat-tue'],
            ['sat-tue'],
            <String>[],
            <String>[],
            <String>[],
            <String>[],
            <String>[],
          ],
        ],
        'without a valid range': [
          ['start-only'],
          ['start-only'],
          [
            <String>[],
            <String>[],
            <String>[],
            <String>[],
            <String>[],
            ['start-only'],
            <String>[],
            <String>[],
            ['reversed'],
            <String>[],
          ],
        ],
      });
    },
  );
  test(
    'civil week crosses December and leap day; Sunday belongs to preceding Monday',
    () {
      expect(dashboardWeek(DateTime(2023)).first, DateTime(2022, 12, 26));
      expect(dashboardWeek(DateTime(2024, 3))[3], DateTime(2024, 2, 29));
    },
  );
  testWidgets('midnight advances today, not a separately browsed day', (
    tester,
  ) async {
    var now = DateTime(2028, 9, 17, 23, 59);
    final cubit = dashboardCubit(now: () => now);
    await cubit.ready;
    expect(cubit.state.filtered(DashboardFilter.weekend), hasLength(2));
    now = DateTime(2028, 9, 18);
    await tester.pump(const Duration(minutes: 1));
    expect(cubit.state.today, now);
    expect(cubit.state.selectedDay, now);
    expect(cubit.state.filtered(DashboardFilter.weekend), isEmpty);
    cubit.selectDay(dashboardMonday);
    now = DateTime(2028, 9, 19);
    await tester.pump(const Duration(days: 1));
    expect(cubit.state.today, now);
    expect(cubit.state.selectedDay, dashboardMonday);
    await cubit.close();
  });

  test(
    'open family, no placeholders; cap all counts, keep server order and five-card limit',
    () async {
      final cubit = dashboardCubit(
        field: dashboardField(
          capped: true,
          requests: [
            for (final status in [7, 6, 8, 0, 3])
              dashboardRequest('$status', status: status),
            dashboardRequest('pin').copyWith(pinState: 'noAccess'),
            ...dashboardField().requests,
          ],
        ),
      );
      addTearDown(cubit.close);
      await cubit.ready;
      expect(cubit.state.carousel.map((e) => e.id), ['7', '8', '0', '1', '2']);
      expect(cubit.state.count(cubit.state.all.length), '10+');
      expect(cubit.state.all.first.author?.displayName, 'Маша');
    },
  );
  test(
    'account marks survive refresh, undo only the last batch, arrivals stay new',
    () async {
      final store = DashboardMemoryStore();
      final cubit = dashboardCubit(store: store);
      addTearDown(cubit.close);
      await cubit.ready;
      await cubit.markRead('0');
      final write = cubit.markAll();
      cubit.replaceField(
        dashboardField(
          requests: [...dashboardField().requests, dashboardRequest('new')],
        ),
      );
      await write;
      expect(cubit.state.news.single.id, 'new');
      expect(cubit.state.onDay(dashboardMonday).single.isNew, isFalse);
      await cubit.undo();
      expect(cubit.state.news.first.id, '1');
      expect(cubit.state.news.length, 9);
      final restored = dashboardCubit(store: store);
      addTearDown(restored.close);
      await restored.ready;
      final other = dashboardCubit(store: store, viewerId: 'other');
      addTearDown(other.close);
      await other.ready;
      expect(restored.state.news.length, 8);
      expect(other.state.news.length, 9);
    },
  );
  test(
    'failed save rolls back; revocation removes rows even on undo',
    () async {
      final store = DashboardMemoryStore()..fail = true;
      final cubit = dashboardCubit(store: store);
      addTearDown(cubit.close);
      await cubit.ready;
      expect(await cubit.markAll(), isFalse);
      expect(cubit.state.news.length, 9);
      store.fail = false;
      await cubit.markAll();
      cubit.replaceField(dashboardField(requests: []));
      await cubit.undo();
      expect(cubit.state.all, isEmpty);
    },
  );
  test(
    'a failed dismissal and concurrent failed undo leave no read mark',
    () async {
      final store = DashboardMemoryStore()..fail = true;
      final cubit = dashboardCubit(store: store);
      addTearDown(cubit.close);
      await cubit.ready;
      final dismissed = cubit.markRead('0');
      final reverted = cubit.undo();
      expect(await dismissed, isFalse);
      expect(await reverted, isFalse);
      expect(cubit.state.news.first.id, '0');
      expect(cubit.state.canUndo, isFalse);
    },
  );

  test(
    'opening a different request does not replace the dismissal undo',
    () async {
      final cubit = dashboardCubit();
      addTearDown(cubit.close);
      await cubit.ready;
      await cubit.markRead('0');
      await cubit.markRead('1', undoable: false);
      await cubit.undo();
      expect(cubit.state.news.first.id, '0');
      expect(cubit.state.news.map((e) => e.id), isNot(contains('1')));
    },
  );
}
