import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_journey.dart';
import 'results_wire.dart';

void main() {
  for (final count in [0, 1, 2, 8]) {
    final wire = ResultsWire(count, total: count == 1 ? 0 : 2);
    fieldTest(
      'RU preview: $count results, no open Requests',
      (field) async {
        await field.app.settle();
        expect(find.byType(ConstellationAppBarRow), findsOneWidget);
        expect(wire.calls, 1);
        if (count == 0) {
          expect(results, findsNothing);
          return;
        }
        final t = field.tester;
        expect(find.text('Сделано вместе'), findsOneWidget);
        expect(find.text(wire.longTitle), findsOneWidget);
        expect(
          find.descendant(of: results, matching: find.byType(TenturaListRow)),
          findsNWidgets(count.clamp(0, 2)),
        );
        final date = DateFormat.yMMMd(
          'ru',
        ).format(DateTime.parse(closedAt).toLocal());
        expect(find.text('Автор0 · $date'), findsOneWidget);
        expect(
          find.textContaining('Мария1'),
          count == 1 ? findsNothing : findsNWidgets(2),
        );
        final calendar = find.byType(DashboardCalendar);
        expect(
          t.getTopLeft(results).dy,
          greaterThan(t.getBottomLeft(calendar).dy),
        );
        t.view.physicalSize = desktop;
        await field.app.settle();
        expect(t.getTopRight(results).dx, lessThan(t.getTopLeft(calendar).dx));
        expect(wire.calls, 1);
        expect(t.takeException(), isNull);
      },
      arrange: noOpen,
      before: wire.install,
      locale: const Locale('ru'),
      window: phone,
      textScale: 1.3,
      startInOverview: true,
    );
  }
  final wire = ResultsWire(2, fail: true);
  fieldTest(
    'failure isolated, retry, detail marks matching closure only, revocation',
    (field) async {
      await field.app.settle();
      final cubit = dashboard(field);
      expect(cubit.state.news, hasLength(2));
      wire.fail = false;
      await press(field, find.text('Retry'));
      final nav = FakeAppNavigator();
      final get = GetIt.I
        ..pushNewScope()
        ..registerSingleton<AppNavigator>(nav);
      try {
        await press(field, find.text(wire.longTitle));
        expect(nav.named('openBeacon').single.args['id'], 'done0');
        expect(cubit.state.news.single.id, 'enoughHelp:done0:1');
        expect(cubit.state.results.items.map((r) => r.beaconId), [
          'done0',
          'done1',
        ]);
        wire.count = 0;
        await field.app.valueOf(cubit.refreshResults);
        await field.app.settle();
        expect(results, findsNothing);
        expect(cubit.state.news, hasLength(1));
      } finally {
        await get.popScope();
      }
    },
    arrange: noOpen,
    before: wire.withEvents,
    startInOverview: true,
    window: desktop,
  );
}
