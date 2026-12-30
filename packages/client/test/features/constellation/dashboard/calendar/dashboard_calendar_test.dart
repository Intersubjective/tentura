import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../support/keyboard_focus.dart';
import '../dashboard_fixture.dart';
import '../../../../support/unread_marker_expectations.dart';

Future<void> _pump(
  WidgetTester tester,
  FieldDashboardCubit cubit, {
  ThemeData? theme,
  bool month = false,
  Size size = const Size(375, 667),
  double scale = 1,
}) async {
  await cubit.ready;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      theme: theme ?? TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: BlocProvider(
          create: (_) => cubit,
          child: BlocBuilder<FieldDashboardCubit, FieldDashboard>(
            builder: (_, state) {
              final calendar = DashboardCalendar(
                state: state,
                actions: DashboardActions(cubit),
                fullPage: month,
              );
              return month
                  ? calendar
                  : Scaffold(
                      body: SingleChildScrollView(
                        child: Padding(
                          padding: TenturaSpacing.screenHPadding,
                          child: calendar,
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
}

const _empty = 'В этот день нет запланированных запросов';

void registerFieldCalendarContrast() {
  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: an unselected new calendar day keeps its accent and a selected day uses its own ink in ${theme.brightness.name}',
      (tester) async {
        final cubit = dashboardCubit(
          field: dashboardField(
            requests: [dashboardRequest('a', start: dashboardMonday)],
          ),
        );
        await _pump(
          tester,
          cubit..selectDay(DateTime(2028, 9, 12)),
          theme: theme,
        );
        final day = find
            .ancestor(of: find.text('11'), matching: find.byType(Ink))
            .first;
        final dot = find.descendant(
          of: day,
          matching: find.byType(TenturaUnreadDot),
        );
        Color dayFill() =>
            (tester.widget<Ink>(day).decoration! as BoxDecoration).color!;
        expectUnreadMarker(tester, dot, surfaces: [dayFill()]);
        await tester.tap(find.text('11'));
        await tester.pumpAndSettle();
        final selectedDot = find.descendant(
          of: day,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).shape == BoxShape.circle,
          ),
        );
        final fill = paintedMarkerFill(tester, selectedDot);
        expect(fill, theme.colorScheme.onPrimary);
        expectMarkerContrast(fill, dayFill());
        expect(tester.takeException(), isNull);
      },
    );
  }
}

void main() {
  testWidgets(
    'local starts sorted by time and ID; opening only consumes that row',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final morning = DateTime(2028, 9, 11, 8, 45).toUtc();
      final cubit = dashboardCubit(
        field: dashboardField(
          capped: true,
          requests: [
            dashboardRequest(
              'late',
              start: DateTime(2028, 9, 11, 23, 59).toUtc(),
            ),
            dashboardRequest('b', start: morning),
            dashboardRequest('a', start: morning),
            dashboardRequest('undated'),
          ],
        ),
      );
      await _pump(tester, cubit);
      expect(find.text('11–17 сентября'), findsOneWidget);
      expect(find.textContaining('undated'), findsNothing);
      expect(find.textContaining('08:45'), findsNWidgets(2));
      expect(find.textContaining('Сад «Росток»'), findsNWidgets(3));
      expect(find.textContaining('Маша'), findsNWidgets(3));
      expect(
        tester
            .widgetList<Text>(find.textContaining('Собрать яблоки'))
            .map((w) => w.data),
        ['Собрать яблоки a', 'Собрать яблоки b', 'Собрать яблоки late'],
      );
      final unseen = find.bySemanticsLabel(
        RegExp('11 сентября.*новые запросы'),
      );
      expect(unseen, findsOneWidget);
      await tester.tap(find.text('Собрать яблоки b'));
      await tester.pumpAndSettle();
      expect(nav.intents, [
        const NavIntent('openBeacon', {'id': 'b'}),
      ]);
      expect(find.text('Новое'), findsNWidgets(2));
      expect(unseen, findsOneWidget);
      await cubit.markAll();
      await tester.pumpAndSettle();
      expect(unseen, findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('начинаются запросы')),
        findsOneWidget,
      );
      await tester.tap(find.text('12'));
      await tester.pumpAndSettle();
      expect(find.text(_empty), findsOneWidget);
      expect(find.textContaining('Собрать'), findsNothing);
      cubit.replaceField(dashboardField());
      await tester.pumpAndSettle();
      expect(find.text('Собрать яблоки 1'), findsOneWidget);
    },
  );

  for (final month in [false, true]) {
    testWidgets('adjacent dates use the whole touch area, month=$month', (
      tester,
    ) async {
      final cubit = dashboardCubit();
      await _pump(tester, cubit, month: month);
      Finder target(String day) => find
          .ancestor(
            of: find.text(day),
            matching: find.byType(InkWell),
          )
          .first;
      final today = tester.getRect(target('11'));
      final tomorrow = tester.getRect(target('12'));
      expect(today.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(today.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(today.right, closeTo(tomorrow.left, 0.01));
      await tester.tapAt(tomorrow.centerLeft + const Offset(1, 0));
      await tester.pumpAndSettle();
      expect(cubit.state.selectedDay, DateTime(2028, 9, 12));
    });

    testWidgets('start tint and weight survive reading, month=$month', (
      tester,
    ) async {
      final cubit = dashboardCubit(
        field: dashboardField(
          requests: [
            dashboardRequest('a', start: dashboardMonday),
          ],
        ),
      )..selectDay(DateTime(2028, 9, 12));
      await _pump(tester, cubit, month: month);
      final context = tester.element(find.text('11'));
      TextStyle style(String day) => tester.widget<Text>(find.text(day)).style!;
      Color? fill(String day) {
        final tile = find.ancestor(
          of: find.text(day),
          matching: find.byType(Ink),
        );
        return (tester.widget<Ink>(tile.first).decoration! as BoxDecoration)
            .color;
      }

      expect(fill('12'), Theme.of(context).colorScheme.primary);
      expect(fill('13'), context.tt.card);
      expect(style('12').fontWeight, FontWeight.w400);
      expect(style('11').decoration, TextDecoration.underline);
      expect(style('12').decoration, isNot(TextDecoration.underline));
      expect(find.byType(TenturaUnreadDot), findsOneWidget);
      await cubit.markRead('a');
      await tester.pumpAndSettle();
      expect(find.byType(TenturaUnreadDot), findsNothing);
      expect(fill('11'), context.tt.selection);
      expect(style('11').fontWeight, FontWeight.w700);
    });
  }

  testWidgets('swipes and arrows keep Saturday and do not consume news', (
    tester,
  ) async {
    final cubit = dashboardCubit();
    await _pump(tester, cubit);
    await tester.tap(find.text('16'));
    await tester.pumpAndSettle();
    expect(find.text('Собрать яблоки 5'), findsOneWidget);
    await tester.drag(find.text('16'), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(cubit.state.selectedDay, DateTime(2028, 9, 23));
    expect(find.text(_empty), findsOneWidget);
    await tester.tap(find.byTooltip('Следующая неделя'));
    await tester.pumpAndSettle();
    expect(cubit.state.selectedDay, DateTime(2028, 9, 30));
    expect(find.text('25 сент. – 1 окт.'), findsOneWidget);
    await tester.drag(find.text('26'), const Offset(200, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Предыдущая неделя'));
    await tester.pumpAndSettle();
    expect(cubit.state.selectedDay, DateTime(2028, 9, 16));
    expect(cubit.state.news, hasLength(9));
  });

  testWidgets(
    'day semantics distinguish starts, today, new and keyboard selection',
    (tester) async {
      final cubit = dashboardCubit();
      await _pump(tester, cubit);
      final today = find.bySemanticsLabel(
        RegExp('11 сентября.*Сегодня.*начинаются запросы.*новые запросы'),
      );
      expect(
        tester.getSemantics(today),
        matchesSemantics(
          isButton: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
          label: tester.getSemantics(today).label,
        ),
      );
      for (var i = 0; i < 10 && !labelHasPrimaryFocus(find.text('12')); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(labelHasPrimaryFocus(find.text('12')), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Собрать яблоки 1'), findsOneWidget);
      await cubit.markRead('0');
      await tester.pumpAndSettle();
      expect(today, findsNothing);
      expect(
        find.bySemanticsLabel(
          RegExp('11 сентября.*Сегодня.*начинаются запросы'),
        ),
        findsOneWidget,
      );
    },
  );

  for (final month in [false, true]) {
    testWidgets(
      '320px RU double text scale: readable controls and list, month=$month',
      (tester) async {
        final cubit = dashboardCubit()..selectDay(DateTime(2028, 9, 30));
        await _pump(
          tester,
          cubit,
          month: month,
          size: const Size(320, 667),
          scale: 2,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('30'), findsOneWidget);
        if (month) {
          await tester.tap(find.byTooltip('Следующий месяц'));
          await tester.pumpAndSettle();
          expect(cubit.state.selectedDay, DateTime(2028, 10));
          await tester.tap(find.byTooltip('Предыдущий месяц'));
          await tester.pumpAndSettle();
          final today = find.text('Сегодня · 11 сентября');
          await tester.ensureVisible(today);
          await tester.tap(today);
        } else {
          cubit.selectDay(dashboardMonday);
        }
        await tester.pumpAndSettle();
        expect(find.text('Собрать яблоки 0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'local midnight advances today, follows only a current selection, month=$month',
      (tester) async {
        var time = DateTime(2028, 9, 30, 23, 59, 59);
        final cubit = dashboardCubit(
          now: () => time,
          field: dashboardField(
            requests: [dashboardRequest('oct', start: DateTime(2028, 10))],
          ),
        );
        await _pump(tester, cubit, month: month);
        expect(find.text(_empty), findsOneWidget);
        time = DateTime(2028, 10);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Собрать яблоки oct'), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('1 октября.*Сегодня')),
          findsOneWidget,
        );
        cubit.selectDay(DateTime(2028, 10, 3));
        time = DateTime(2028, 10, 2);
        await tester.pump(const Duration(days: 1));
        await tester.pumpAndSettle();
        expect(cubit.state.selectedDay, DateTime(2028, 10, 3));
        expect(
          find.bySemanticsLabel(RegExp('2 октября.*Сегодня')),
          findsOneWidget,
        );
      },
    );
  }
  testWidgets(
    'desktop month has Monday-first grid beside selected day and handles revocation',
    (tester) async {
      final cubit = dashboardCubit();
      await _pump(tester, cubit, month: true, size: const Size(1440, 900));
      expect(
        tester.getCenter(find.text('Пт')).dx,
        tester.getCenter(find.text('1')).dx,
      );
      expect(
        tester.getCenter(find.text('Собрать яблоки 0')).dx,
        greaterThan(tester.getCenter(find.text('Вс')).dx),
      );
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      expect(find.text('Собрать яблоки 5'), findsOneWidget);
      cubit.replaceField(dashboardField(requests: []));
      await tester.pumpAndSettle();
      expect(find.text(_empty), findsOneWidget);
      expect(find.byType(TenturaUnreadDot), findsNothing);
    },
  );
}
