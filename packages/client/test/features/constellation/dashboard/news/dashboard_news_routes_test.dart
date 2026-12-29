import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';

void main() {
  fieldTest(
    'desktop: All preserves news; empty-page Back leaves the undo on that page',
    (field) async {
      final tester = field.tester;
      await field.showOverview();
      final overview = find.byType(FieldOverview);
      final cubit = tester.element(overview).read<FieldDashboardCubit>();
      final news = find.byType(DashboardNews);
      expect(tester.getSize(news).width, lessThan(720));
      await tester.tap(find.descendant(of: news, matching: find.text('Все')));
      final page = find.byType(FieldDashboardScreen);
      await field.app.until('All news', () => page.evaluate().isNotEmpty);
      await field.app.settle();
      expect(cubit.state.news.single.id, 'B-move');
      await tester.drag(find.text('Move'), const Offset(120, 0));
      await field.app.settle();
      expect(cubit.state.news, isEmpty);
      expect(find.text('Отменить'), findsOneWidget);
      await tester.tap(find.text('Вернуться к обзору'));
      await field.app.settle();
      expect(page, findsNothing);
      expect(overview, findsOneWidget);
      expect(news, findsNothing);
      expect(find.text('Отменить'), findsNothing);
    },
    locale: const Locale('ru'),
    window: const Size(1440, 900),
    arrange: (server) {
      server.parts = {
        'requests': [fieldRequest('B-move', 'Move')],
      };
    },
  );
}
