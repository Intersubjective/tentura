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
    'each section pushes on the Field stack and Back retains the same dashboard',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final overview = find.byType(FieldOverview);
      final cubit = tester.element(overview).read<FieldDashboardCubit>();
      expect(cubit.state.news.single.id, 'B-move');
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
        expect(cubit.state.news.single.id, 'B-move');
      }
    },
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-move', 'Move')],
      };
    },
  );

  fieldTest(
    'platform history from Month uncovers the selected day on Overview',
    (field) async {
      await field.showOverview();
      final tester = field.tester;
      final overview = find.byType(FieldOverview);
      final cubit = tester.element(overview).read<FieldDashboardCubit>();
      DashboardActions(cubit).show(DashboardPage.month);
      await field.app.settle();
      expect(field.app.address, '$kPathConstellation/overview/month');
      final date = DateTime(2028, 9, 23);
      cubit.selectDay(date);
      await field.app.settle();
      // A browser history change sends the destination URL, not a pop.
      await field.app.followLink(kPathConstellation);
      expect(find.byType(FieldDashboardScreen), findsNothing);
      expect(tester.element(overview).read<FieldDashboardCubit>(), same(cubit));
      expect(cubit.state.selectedDay, date);
    },
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-move', 'Move')],
      };
    },
  );
}
