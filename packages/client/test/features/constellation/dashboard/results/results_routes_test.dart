import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_journey.dart';
import '../../../../support/statement_app_harness.dart';
import 'results_wire.dart';

void main() {
  for (final size in [phone, desktop]) {
    final wire = ResultsWire(8, total: 7);
    var attempts = 0;
    Completer<Object?>? latePage;
    fieldTest(
      'All: retry, overlapping page, authorized names and Back $size',
      (field) async {
        final t = field.tester;
        await field.app.settle();
        final cubit = dashboard(field);
        final day = DateTime(2027, 1, 7);
        cubit.selectDay(day);
        await field.app.settle();
        final all = find.descendant(of: results, matching: find.text('Все'));
        await t.ensureVisible(all);
        await field.app.settle();
        final scroll = find
            .descendant(
              of: find.byType(FieldOverview),
              matching: find.byType(Scrollable),
            )
            .first;
        double offset() => t.state<ScrollableState>(scroll).position.pixels;
        final before = offset();
        await press(field, all);
        await field.app.settle();
        expect(field.app.address, '$kPathConstellation/overview/results');
        expect(dashboard(field), same(cubit));
        expect(cubit.state.news, hasLength(2));
        await press(field, find.text('Показать ещё участников').first);
        expect(find.textContaining('Мария6'), findsOneWidget);
        expect(find.textContaining('Мария5'), findsNothing);
        await press(field, find.text('Загрузить ещё'));
        await press(field, find.text('Повторить'));
        expect(
          cubit.state.results.items.map((r) => r.beaconId),
          List.generate(8, (i) => 'done$i'),
        );
        expect(cubit.state.news, hasLength(2));
        final nav = FakeAppNavigator();
        final get = GetIt.I
          ..pushNewScope()
          ..registerSingleton<AppNavigator>(nav);
        try {
          await press(field, find.text('Заголовок1'));
          expect(nav.named('openBeacon').single.args['id'], 'done1');
        } finally {
          await get.popScope();
        }
        await field.app.goBack();
        await field.app.settle();
        expect(offset(), closeTo(before, 0.1));
        expect(cubit.state.selectedDay, day);
        expect(find.textContaining('Мария6'), findsNothing);
        await press(field, all);
        await field.app.settle();
        await field.app.valueOf(cubit.refreshResults);
        await field.app.settle();
        latePage = Completer<Object?>();
        await field.app.begin(cubit.moreResults);
        await field.app.settle();
        expect(
          cubit.state.results.loading,
          isTrue,
          reason:
              'attempts=$attempts continuation=${cubit.state.results.continuation} failed=${cubit.state.results.failed} closed=${cubit.isClosed}',
        );
        wire.count = 1;
        await field.app.valueOf(cubit.refreshResults);
        latePage!.complete({
          '__typename': 'v2_DashboardResultsPage',
          'results': [wire.row(7)],
          'continuation': null,
        });
        await field.app.settle();
        expect(cubit.state.results.items.single.beaconId, 'done0');
        Never revoked(PeerRequest request) => throw const PeerRejection(1002);
        field.app.peer.surroundings['dashboardResultHelpers'] = revoked;
        await press(field, find.text('Показать ещё участников'));
        expect(find.text('Пока нет результатов'), findsOneWidget);
        await press(field, find.text('Вернуться к обзору'));
        expect(find.byType(FieldOverview), findsOneWidget);
        expect(cubit.state.news, hasLength(2));
        expect(t.takeException(), isNull);
      },
      before: (app) {
        wire.withEvents(app);
        Object? page(PeerRequest request) {
          if (request.variables['continuation'] == null) {
            return wire.page(request);
          }
          expect(request.variables['continuation'], 'next');
          if (++attempts == 1) throw const PeerRejection(1001);
          if (latePage != null) return latePage!.future;
          return {
            '__typename': 'v2_DashboardResultsPage',
            'results': [for (var i = 1; i < 8; i++) wire.row(i)],
            'continuation': null,
          };
        }

        Object helpers(PeerRequest request) {
          expect(request.variables['continuation'], 'more0');
          return {
            '__typename': 'v2_DashboardHelpersPage',
            'people': [person(3), person(4), person(6)],
            'continuation': null,
          };
        }

        app.peer.surroundings.addAll({
          'dashboardResults': page,
          'dashboardResultHelpers': helpers,
        });
      },
      arrange: noOpen,
      window: size,
      locale: const Locale('ru'),
      textScale: 1.3,
      startInOverview: true,
    );
  }
}
