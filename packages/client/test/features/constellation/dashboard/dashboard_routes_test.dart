import 'package:tentura/app/router/root_router.dart';
import 'package:get_it/get_it.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../support/field_journey.dart';
import '../../../support/field_search_wire.dart';

void main() {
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
