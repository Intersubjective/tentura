import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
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

({bool tinted, FontWeight? weight, int dots}) _dayMarkers(
  WidgetTester tester,
  int day,
) {
  final number = find.text('$day');
  final tile = find.ancestor(of: number, matching: find.byType(Ink)).first;
  final fill = (tester.widget<Ink>(tile).decoration! as BoxDecoration).color;
  return (
    tinted: fill == tester.element(number).tt.selection,
    weight: tester.widget<Text>(number).style?.fontWeight,
    dots: find
        .descendant(of: tile, matching: find.byType(TenturaUnreadDot))
        .evaluate()
        .length,
  );
}

({bool tinted, FontWeight weight, int dots}) _markers({
  required bool occupied,
  bool unread = false,
}) => (
  tinted: occupied,
  weight: occupied ? FontWeight.w700 : FontWeight.w400,
  dots: unread ? 1 : 0,
);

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

  for (final (month, surface) in [
    (false, 'Week strip'),
    (true, 'Month grid'),
  ]) {
    testWidgets(
      '$surface highlights every covered day and clears all its dots on read',
      (tester) async {
        final cubit = dashboardCubit(
          field: dashboardField(
            requests: [
              dashboardRequest(
                'range',
                start: DateTime(2028, 9, 12, 10).toUtc(),
              ).copyWith(endAt: DateTime(2028, 9, 14, 18).toUtc()),
            ],
          ),
        )..selectDay(DateTime(2028, 9, 16));
        await _pump(tester, cubit, month: month);
        final unread = [
          for (var day = 11; day <= 15; day++) _dayMarkers(tester, day),
        ];
        expect(await cubit.markRead('range'), isTrue);
        await tester.pumpAndSettle();
        final read = [
          for (var day = 11; day <= 15; day++) _dayMarkers(tester, day),
        ];
        expect(
          {'unread': unread, 'read': read},
          {
            for (final isNew in [true, false])
              isNew ? 'unread' : 'read': [
                _markers(occupied: false),
                for (var day = 12; day <= 14; day++)
                  _markers(occupied: true, unread: isNew),
                _markers(occupied: false),
              ],
          },
        );
      },
    );

    testWidgets(
      '$surface ignores enough-help Requests but shows open and needs-help ranges',
      (tester) async {
        final needsHelp = dashboardRequest(
          'needs-help',
          status: 7,
          start: DateTime(2028, 9, 14, 10),
        ).copyWith(endAt: DateTime(2028, 9, 16, 18));
        final cubit = dashboardCubit(
          field: dashboardField(
            requests: [
              dashboardRequest(
                'enough-alone',
                status: 8,
                start: DateTime(2028, 9, 11, 10),
              ).copyWith(endAt: DateTime(2028, 9, 12, 18)),
              for (final (id, status) in [
                ('enough-shared', 8),
                ('open', 0),
              ])
                dashboardRequest(
                  id,
                  status: status,
                  start: DateTime(2028, 9, 14, 10),
                ).copyWith(endAt: DateTime(2028, 9, 16, 18)),
              needsHelp,
            ],
          ),
        )..selectDay(DateTime(2028, 9, 17));
        await _pump(tester, cubit, month: month);
        final markers = [
          for (var day = 11; day <= 16; day++) _dayMarkers(tester, day),
        ];
        final rows = <List<String>>[];
        for (var day = 11; day <= 16; day++) {
          final number = find.text('$day');
          await tester.ensureVisible(number);
          await tester.tap(number);
          await tester.pumpAndSettle();
          rows.add(
            tester
                .widgetList<Text>(
                  find.descendant(
                    of: find.byType(CalendarAgenda),
                    matching: find.textContaining('Собрать яблоки'),
                  ),
                )
                .map((text) => text.data!)
                .toList()
              ..sort(),
          );
        }
        // Needs-help alone must still drive the tint and dot, not just its row.
        cubit
          ..replaceField(dashboardField(requests: [needsHelp]))
          ..selectDay(DateTime(2028, 9, 17));
        await tester.pumpAndSettle();
        final needsHelpMarkers = [
          for (var day = 14; day <= 16; day++) _dayMarkers(tester, day),
        ];
        expect(
          {
            'markers': markers,
            'rows': rows,
            'needsHelpMarkers': needsHelpMarkers,
          },
          {
            'markers': [
              for (var day = 11; day <= 13; day++) _markers(occupied: false),
              for (var day = 14; day <= 16; day++)
                _markers(occupied: true, unread: true),
            ],
            'needsHelpMarkers': [
              for (var day = 14; day <= 16; day++)
                _markers(occupied: true, unread: true),
            ],
            'rows': [
              <String>[],
              <String>[],
              <String>[],
              for (var day = 14; day <= 16; day++)
                ['Собрать яблоки needs-help', 'Собрать яблоки open'],
            ],
          },
        );
      },
    );

    testWidgets(
      '$surface agenda orders overlapping ranges by start time and breaks ties by ID',
      (tester) async {
        final tiedStart = DateTime(2028, 9, 13, 9);
        final cubit = dashboardCubit(
          field: dashboardField(
            requests: [
              dashboardRequest('late', start: DateTime(2028, 9, 13, 12)),
              dashboardRequest(
                'b',
                start: tiedStart,
              ).copyWith(title: 'Собрать яблоки Alpha'),
              dashboardRequest(
                'a',
                start: tiedStart,
              ).copyWith(title: 'Собрать яблоки Zulu'),
              dashboardRequest(
                'yesterday',
                start: DateTime(2028, 9, 12, 20),
              ).copyWith(endAt: DateTime(2028, 9, 13, 18)),
            ],
          ),
        );
        await _pump(tester, cubit, month: month);
        await tester.tap(find.text('13'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<Text>(find.textContaining('Собрать яблоки'))
              .map((w) => w.data),
          [
            'Собрать яблоки yesterday',
            'Собрать яблоки Zulu',
            'Собрать яблоки Alpha',
            'Собрать яблоки late',
          ],
        );
      },
    );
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
