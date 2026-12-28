import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import '../fixtures/field_viewer_session.dart';
import 'dashboard_fixture.dart';

void main() {
  for (final compact in [true, false]) {
    testWidgets(
      'real Field opens Overview, search and graph; compact=$compact',
      (tester) async {
        final session = FieldViewerSession(
          tester,
          overview: true,
          fieldResponse: dashboardWire,
        );
        await session.run(() async {
          expect(session.field.state.viewMode, ConstellationViewMode.overview);
          final dashboard = session.context.read<FieldDashboardCubit>();
          final state = dashboard.state;
          expect(state.count(state.all.length), '1+');
          final entry = state.onDay(dashboardMonday).single;
          expect(entry.isNew, isTrue);
          expect(entry.author?.displayName, 'Ann');
          expect(entry.request.addressLabel, 'Orchard');
          expect(entry.request.viewerIsRoomParticipant, isTrue);
          final news = find.byType(DashboardNews);
          final network = find.byType(DashboardNetwork);
          final calendar = find.byType(DashboardCalendar);
          expect(
            tester.getTopLeft(news).dy,
            lessThan(tester.getTopLeft(network).dy),
          );
          if (compact) {
            expect(find.bySemanticsLabel('Обзор'), findsOneWidget);
            expect(
              tester.getTopLeft(calendar).dy,
              greaterThan(tester.getTopLeft(network).dy),
            );
          } else {
            expect(
              tester.getTopLeft(calendar).dx,
              greaterThan(tester.getTopLeft(network).dx),
            );
          }
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.search')),
          );
          await session.pump();
          expect(session.field.fieldSearch.isOpen, isTrue);
          session.field.fieldSearch.back();
          await session.pump();
          await dashboard.markAll();
          await session.pump();
          expect(news, findsNothing);
          await dashboard.undo();
          await session.pump();
          expect(news, findsOneWidget);
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.view_mode.map')),
          );
          await session.pump();
          expect(session.field.state.viewMode, ConstellationViewMode.map);
          expect(network, findsNothing);
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.view_mode.overview')),
          );
          await session.pump();
          expect(network, findsOneWidget);
          expect(tester.takeException(), isNull);
        }, compact: compact);
      },
    );
  }
}
