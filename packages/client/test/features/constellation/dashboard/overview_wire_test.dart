import 'package:flutter/widgets.dart' show PageView;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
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
            tester.getTopLeft(network).dy - tester.getBottomLeft(news).dy,
            greaterThanOrEqualTo(tester.element(network).tt.cardGap),
          );
          final weekCard = find.descendant(
            of: calendar,
            matching: find.byType(TenturaTechCard),
          );
          final weekTop = tester.getTopLeft(weekCard.first).dy;
          if (compact) {
            expect(find.bySemanticsLabel('Обзор'), findsOneWidget);
            expect(
              tester.getTopLeft(calendar).dy - tester.getBottomLeft(network).dy,
              greaterThanOrEqualTo(tester.element(network).tt.cardGap),
            );
          } else {
            final newsCard = find.descendant(
              of: news,
              matching: find.byType(TenturaTechCardStatic),
            );
            expect(weekTop, tester.getTopLeft(newsCard.first).dy);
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
          if (!compact) {
            final carousel = find.descendant(
              of: network,
              matching: find.byType(PageView),
            );
            expect(tester.getTopLeft(weekCard.first).dy, weekTop);
            expect(tester.getTopLeft(carousel).dy, weekTop);
          }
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
