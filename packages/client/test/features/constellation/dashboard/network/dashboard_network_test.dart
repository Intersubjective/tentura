import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository_mock.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../../support/constellation_store_fixture.dart';
import '../../../../support/fake_app_navigator.dart';
import '../dashboard_fixture.dart';

const _phone = Size(375, 667);
const _desktop = Size(1440, 900);

Future<FieldDashboardCubit> _mount(
  WidgetTester tester, {
  Size size = _phone,
  bool fullPage = false,
  double scale = 1,
  ConstellationField? field,
  FieldDashboardCubit? session,
}) async {
  final cubit = session ?? dashboardCubit(field: field);
  // Close in the test body, before the binding checks for midnight timers.
  await cubit.ready;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: TenturaResponsiveScope(
          child: BlocBuilder<FieldDashboardCubit, FieldDashboard>(
            bloc: cubit,
            builder: (context, state) {
              final network = DashboardNetwork(
                state: state,
                actions: DashboardActions(cubit),
                fullPage: fullPage,
              );
              if (fullPage) return network;
              return Scaffold(
                body: SingleChildScrollView(
                  child: Center(
                    child: SizedBox(
                      width: size == _desktop ? 557 : size.width - 32,
                      child: network,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

Finder _title(String id) => find.text('Собрать яблоки $id');

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _Repo extends Fake implements ConstellationRepositoryPort {}

void main() {
  for (final size in [const Size(320, 568), _phone, _desktop]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('Independent footer, RU $size at $scale', (tester) async {
        final store = ConstellationStoreFixture(_Repo(), accountId: 'viewer');
        final hides = ConstellationFieldHideCase(
          ConstellationFieldHideRepositoryMock(),
          store.store,
        );
        final request = dashboardRequest('long', start: dashboardMonday)
            .copyWith(
              title: 'Отвезти саженцы в питомник ' * 6,
              addressLabel: 'Длинная улица ' * 8,
              viewerHasActiveHelpOffer: true,
            );
        final cubit = await _mount(
          tester,
          size: size,
          scale: scale,
          session: dashboardCubit(
            field: dashboardField(requests: [request]),
            hideCase: hides,
          ),
        );
        final cross = find.byTooltip('Скрыть запрос');
        for (final row in [request, request.copyWith(authorId: 'unknown')]) {
          cubit.replaceField(dashboardField(requests: [row]));
          await tester.pumpAndSettle();
          final rect = tester.getRect(cross);
          expect(rect.shortestSide, greaterThanOrEqualTo(48));
          final page = tester.getRect(find.byType(PageView));
          expect(rect.right, closeTo(page.right, 2));
          expect(rect.bottom, closeTo(page.bottom, 12));
          expect(
            rect.overlaps(tester.getRect(find.text(request.title))),
            isFalse,
          );
          expect(rect.overlaps(tester.getRect(find.text('Новое'))), isFalse);
          expect(tester.takeException(), isNull);
        }
        for (final row in [
          request.copyWith(isMine: true),
          request.copyWith(viewerIsRoomParticipant: true),
        ]) {
          cubit.replaceField(dashboardField(requests: [row]));
          await tester.pumpAndSettle();
          expect(cross, findsNothing);
          expect(find.text(request.title), findsOneWidget);
        }
        await cubit.close();
      });
    }
  }

  testWidgets(
    'phone peeks, swipes without reading, restores and clamps on refresh',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _mount(tester, field: dashboardField(capped: true));
      final pager = find.byType(PageView);
      expect(find.text('Все 9+'), findsOneWidget);
      expect(find.text('Новых: 9+'), findsOneWidget);
      expect(find.byTooltip('Следующий запрос'), findsNothing);
      final cards = find.descendant(
        of: pager,
        matching: find.byType(BeaconIdentityTile),
      );
      expect(cards, findsNWidgets(2));
      final peek =
          tester.getTopRight(pager).dx - tester.getTopLeft(_title('1')).dx;
      expect(peek, greaterThan(0));
      expect(peek, lessThan(40));
      await tester.pump(const Duration(minutes: 1));
      expect(cubit.state.cardIndex, 0);
      await tester.drag(pager, const Offset(-240, 0));
      await tester.pumpAndSettle();
      expect(cubit.state.cardIndex, 1);
      expect(nav.intents, isEmpty);
      await _tap(tester, find.text('Новых: 9+'));
      expect(
        nav.named('openPath').single.args['path'],
        endsWith('/overview/network'),
      );
      expect(cubit.state.news, hasLength(9));
      await tester.pumpWidget(const SizedBox.shrink());
      await _mount(tester, session: cubit);
      expect(_title('1').hitTestable(), findsOneWidget);
      cubit.replaceField(dashboardField(requests: [dashboardRequest('only')]));
      await tester.pumpAndSettle();
      expect(cubit.state.cardIndex, 0);
      expect(_title('only').hitTestable(), findsOneWidget);
      await _tap(tester, find.textContaining('Маша'));
      expect(nav.named('openBeacon').single.args['id'], 'only');
      expect(cubit.state.news, isEmpty);
      expect(find.textContaining('Новых:'), findsNothing);
      expect(find.text('Новое'), findsNothing);
      await cubit.close();
    },
  );

  testWidgets(
    'desktop arrows page through five cards, keyboard opens the focused request',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _mount(tester, size: _desktop);
      final previous = find.byTooltip('Предыдущий запрос');
      final next = find.byTooltip('Следующий запрос');
      expect(find.text('1 / 5'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_left),
            )
            .onPressed,
        isNull,
      );
      for (var i = 1; i < 5; i++) {
        await _tap(tester, next);
        expect(_title('$i').hitTestable(), findsOneWidget);
      }
      expect(find.text('5 / 5'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_right),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, previous);
      expect(cubit.state.cardIndex, 3);
      expect(cubit.state.news, hasLength(9));
      final node = tester.getSemantics(_title('3'));
      expect(
        node,
        matchesSemantics(
          label: node.label,
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );
      expect(node.label, contains('Собрать яблоки 3'));
      expect(node.label, contains('Новое'));
      Focus.of(tester.element(_title('3'))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(cubit.state.cardIndex, 4);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(nav.named('openBeacon').single.args['id'], '4');
      expect(cubit.state.news, hasLength(8));
      await cubit.close();
    },
  );

  testWidgets(
    'week and weekend use local start order; All keeps undated and handles revocations',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final field = dashboardField(
        capped: true,
        requests: [
          dashboardRequest('undated'),
          dashboardRequest('next', start: DateTime(2028, 9, 18)),
          dashboardRequest('late', start: DateTime(2028, 9, 16, 16)),
          dashboardRequest('early', start: DateTime(2028, 9, 16, 9).toUtc()),
          dashboardRequest('mon', start: dashboardMonday),
        ],
      );
      final cubit = await _mount(tester, field: field, fullPage: true);
      expect(_title('undated'), findsOneWidget);
      expect(find.text('5+'), findsOneWidget);
      cubit.shiftWeek(1);
      await _tap(tester, find.text('На неделе'));
      expect(cubit.state.filter, DashboardFilter.week);
      expect(_title('next'), findsNothing);
      expect(_title('undated'), findsNothing);
      expect(
        tester.getTopLeft(_title('mon')).dy,
        lessThan(tester.getTopLeft(_title('early')).dy),
      );
      await _tap(tester, find.text('В выходные'));
      expect(cubit.state.filter, DashboardFilter.weekend);
      expect(_title('mon'), findsNothing);
      expect(
        tester.getTopLeft(_title('early')).dy,
        lessThan(tester.getTopLeft(_title('late')).dy),
      );
      expect(cubit.state.news, hasLength(5));
      final late = _title('late');
      final semantics = tester.getSemantics(late);
      expect(semantics.label, contains('Собрать яблоки late'));
      expect(semantics.label, contains('16:00'));
      Focus.of(tester.element(late)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(nav.named('openBeacon').single.args['id'], 'late');
      expect(find.text('Новое'), findsOneWidget);
      cubit.replaceField(dashboardField(requests: [dashboardRequest('other')]));
      await tester.pumpAndSettle();
      expect(find.text('На эти даты нет запросов'), findsOneWidget);
      await _tap(tester, find.text('Открыто'));
      expect(_title('other'), findsOneWidget);
      cubit.replaceField(dashboardField(requests: []));
      await tester.pumpAndSettle();
      expect(
        find.text('В вашей сети пока нет открытых запросов'),
        findsOneWidget,
      );
      expect(find.byType(BackButton), findsOneWidget);
      await cubit.close();
    },
  );

  testWidgets(
    'fractional text, no known author: cover opens the refreshed request',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _mount(tester, scale: 1.15);
      final request = dashboardRequest('replacement', start: dashboardMonday)
          .copyWith(
            authorId: 'absent',
            endAt: dashboardMonday.add(const Duration(hours: 2)),
            title: 'Отвезти саженцы в питомник',
          );
      cubit.replaceField(dashboardField(requests: [request]));
      await tester.pumpAndSettle();
      expect(find.textContaining('Маша'), findsNothing);
      expect(find.textContaining('00:00–02:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.byType(BeaconIdentityTile));
      expect(nav.named('openBeacon').single.args['id'], request.id);
      expect(find.text('Новое'), findsNothing);
      expect(tester.takeException(), isNull);
      await cubit.close();
    },
  );

  for (final page in [false, true]) {
    testWidgets('320px RU with 2x text and long metadata: full page=$page', (
      tester,
    ) async {
      final nav = registerFakeAppNavigator();
      final long = 'Длинное название ' * 10;
      final field = dashboardField(
        capped: true,
        requests: [
          dashboardRequest(
            'long',
            start: dashboardMonday,
          ).copyWith(title: long, addressLabel: long),
          dashboardRequest('short'),
        ],
      );
      final cubit = await _mount(
        tester,
        size: const Size(320, 600),
        scale: 2,
        field: field,
        fullPage: page,
      );
      expect(find.text(long), findsWidgets);
      expect(tester.takeException(), isNull);
      if (page) {
        await _tap(tester, find.text('В выходные'));
        expect(find.text('На эти даты нет запросов'), findsOneWidget);
      } else {
        await _tap(tester, find.text('Все 2+'));
        expect(nav.named('openPath'), hasLength(1));
      }
      expect(tester.takeException(), isNull);
      await cubit.close();
    });
  }
}
