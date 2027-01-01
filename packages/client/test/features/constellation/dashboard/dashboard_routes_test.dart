import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../support/burst_coalescer_test_timing.dart';
import '../../../support/field_journey.dart';
import '../../../support/field_search_wire.dart';
import 'dashboard_fixture.dart';
import 'event_queue_journey.dart';
import 'news/news_expectations.dart';

void main() {
  _liveRoutes();
  fieldTest(
    'a cold Month link opens Month over Overview and a bare reset returns to Overview',
    (field) async {
      final tester = field.tester;
      final month = find.byType(FieldDashboardScreen);
      expect(field.app.address, '$kPathConstellation/overview/month');
      expect(tester.widget<FieldDashboardScreen>(month).section, 'month');
      final dashboard = tester.element(month).read<FieldDashboardCubit>();
      await field.app.goBack();
      final overview = find.byType(FieldOverview);
      await field.app.until(
        'Overview appears beneath Month',
        () => overview.evaluate().isNotEmpty,
      );
      expect(field.app.address, kPathConstellation);
      expect(
        tester.element(overview).read<FieldDashboardCubit>(),
        same(dashboard),
      );
      final router = GetIt.I<RootRouter>();
      await field.app.followLink(kPathMyWork);
      expect(field.app.address, kPathMyWork);
      await router.resetToHome();
      await field.app.settle();
      expect(field.app.address, kPathConstellation);
      expect(overview, findsOneWidget);
    },
    path: '$kPathConstellation/overview/month',
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-board', 'Carry the board')],
      };
    },
  );

  fieldTest(
    'each section pushes on the Field stack and Back retains the same dashboard',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final overview = find.byType(FieldOverview);
      final cubit = tester.element(overview).read<FieldDashboardCubit>();
      expect(cubit.state.news.single.id, 'B-move:newRequest');
      for (final section in DashboardPage.values) {
        DashboardActions(cubit).show(section);
        final page = find.byType(FieldDashboardScreen);
        await field.app.until('section', () => page.evaluate().isNotEmpty);
        await field.app.settle();
        expect(tester.widget<FieldDashboardScreen>(page).section, section.name);
        expect(tester.element(page).read<FieldDashboardCubit>(), same(cubit));
        await tester.binding.handlePopRoute();
        await field.app.settle();
        expect(page, findsNothing);
        expect(
          tester.element(overview).read<FieldDashboardCubit>(),
          same(cubit),
        );
        expect(cubit.state.news.single.id, 'B-move:newRequest');
      }
    },
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-move', 'Move')],
      };
    },
  );

  fieldTest(
    'platform history from Month uncovers the same Overview opened by default Home',
    (field) async {
      expect(field.app.address, kPathConstellation);
      await field.app.until(
        'Overview loads',
        () => find.byType(FieldOverview).evaluate().isNotEmpty,
      );
      final tester = field.tester;
      final overview = find.byType(FieldOverview);
      final cubit = tester.element(overview).read<FieldDashboardCubit>();
      final date = DateTime(2028, 9, 23);
      cubit.selectDay(date);
      await field.app.settle();
      DashboardActions(cubit).show(DashboardPage.month);
      await field.app.settle();
      expect(field.app.address, '$kPathConstellation/overview/month');
      expect(find.byType(FieldDashboardScreen), findsOneWidget);
      // A browser history change sends the destination URL, not a pop.
      await field.app.followLink(kPathConstellation);
      expect(find.byType(FieldDashboardScreen), findsNothing);
      expect(tester.element(overview).read<FieldDashboardCubit>(), same(cubit));
      expect(cubit.state.selectedDay, date);
    },
    path: kPathHome,
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-move', 'Move')],
      };
    },
  );
}

void _liveRoutes() {
  for (final section in DashboardPage.values) {
    queueTest(
      'live ${section.name} page reflects remote marks without losing the browsing position',
      (field, peer) async {
        final tester = field.tester;
        final cubit = field.dashboard;
        final day = dashboardDay(dashboardMonday, 1);
        cubit
          ..selectDay(day)
          ..selectCard(1)
          ..setFilter(DashboardFilter.week);
        await field.app.settle();
        final card = cubit.state.carousel[1].id;
        DashboardActions(cubit).show(section);
        await field.app.settle();
        final page = pushedDashboard;
        void sameSession() {
          expect(tester.element(page).read<FieldDashboardCubit>(), same(cubit));
          expect(cubit.state.selectedDay, day);
          expect(cubit.state.filter, DashboardFilter.week);
          expect(cubit.state.cardIndex, 1);
          expect(cubit.state.carousel[cubit.state.cardIndex].id, card);
        }

        sameSession();
        double? saved;
        Finder list() => inSurface(
          page,
          find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        ).first;
        double offset() =>
            tester.state<ScrollableState>(list()).position.pixels;
        if (section == DashboardPage.news) {
          await tester.drag(list(), const Offset(0, -180));
          await field.app.settle();
          saved = offset();
          expect(saved, greaterThan(0));
        }
        Finder unreadCount(int total) => inSurface(
          inSurface(eventsPanel, find.byType(TenturaCountBadge)),
          find.text('$total'),
        );
        final marker = switch (section) {
          DashboardPage.news => unreadCount(peer.rows.length),
          DashboardPage.network => inSurface(page, find.text('Новое')),
          DashboardPage.month => inSurface(page, find.byType(TenturaUnreadDot)),
          DashboardPage.results ||
          DashboardPage.friends ||
          DashboardPage.friendRequests => null,
        };
        if (marker != null) expect(marker, findsOneWidget);
        expect(cubit.state.totalUnread, 25);
        peer.rows.removeAt(0);
        field.app.realtime.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.constellationField,
            aggregateId: 'global',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await tester.pump();
        await tester.pump(burstCoalescerSettleTimeout);
        await field.app.settle(rounds: 20);
        sameSession();
        if (marker != null) expect(marker, findsNothing);
        expect(cubit.state.totalUnread, 24);
        expect(cubit.state.news.first.title, 'Ферма 0');
        expect(cubit.state.newCount, 0);
        if (saved != null) {
          expect(unreadCount(peer.rows.length), findsOneWidget);
          expect(offset(), closeTo(saved, .1));
        }
        await field.app.goBack();
        expect(field.dashboard, same(cubit));
        field.preview(24, 0, ['Ферма 0', 'Ферма 1', 'Ферма 2']);
      },
      rows: [
        dashboardEvent('garden', title: 'Сад'),
        for (var i = 0; i < 24; i++)
          dashboardEvent('farm-$i', type: 'closure', title: 'Ферма $i'),
      ],
      requests: [onMonday('garden', 'Сад'), onMonday('tools', 'Инструменты')],
    );
  }
}
