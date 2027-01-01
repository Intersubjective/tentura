import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../../support/count_badge_expectations.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_journey.dart';
import '../../../../support/statement_app_harness.dart';
import '../../../../support/unread_marker_expectations.dart';
import '../../fixtures/field_viewer_session.dart';
import '../dashboard_fixture.dart';
import '../event_queue_journey.dart';
import 'news_expectations.dart';

const _markAll = 'Отметить всё прочитанным';
const _read = 'Отметить прочитанным';
const _undo = 'Отменить';

Finder _title(int i) =>
    find.textContaining('Собрать яблоки $i', findRichText: true);
Finder _eventDismiss(int i, Size layoutSize) {
  final label = '$_read: Собрать яблоки $i';
  if (_wideEventsLayout(layoutSize)) {
    return find.byTooltip(label);
  }
  return find.bySemanticsLabel(label);
}

bool _wideEventsLayout(Size size) => size.width >= 600;

Future<void> _dismissRow(
  WidgetTester tester,
  int index,
  Size layoutSize,
) async {
  final title = _title(index);
  await tester.ensureVisible(title);
  if (_wideEventsLayout(layoutSize)) {
    await tester.tap(_eventDismiss(index, layoutSize).hitTestable());
  } else {
    await tester.drag(title.hitTestable(), const Offset(-130, 0));
  }
  await tester.pumpAndSettle();
}

Future<FieldDashboardCubit> _pumpNews(
  WidgetTester tester, {
  bool fullPage = false,
  bool reduceMotion = false,
  double scale = 1,
  Size size = const Size(375, 667),
  DashboardMemoryStore? store,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final cubit = dashboardCubit(
    field: dashboardField(capped: true),
    store: store,
  );

  await cubit.ready;
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      home: BlocProvider(
        create: (_) => cubit,
        child: BlocBuilder<FieldDashboardCubit, FieldDashboard>(
          builder: (context, state) {
            final news = DashboardNews(
              state: state,
              actions: DashboardActions(cubit),
              fullPage: fullPage,
            );
            if (fullPage) return news;
            return Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    if (state.news.isNotEmpty) news,
                    const SizedBox(height: 1300),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

void registerFieldNewsContrast() {
  for (final theme in unreadMarkerThemes) {
    fieldTest(
      'Unread marker: reading an event clears its accent Request day dot in ${theme.brightness.name}',
      (field) async {
        final tester = field.tester;
        await field.showOverview();
        final news = find.byType(DashboardNews);
        tester
            .element(news)
            .read<FieldDashboardCubit>()
            .selectDay(dashboardMonday.add(const Duration(days: 1)));
        await field.app.settle();
        // Compact Events have an author avatar, not a second unread dot.
        // The Request's day carries the dot until the event is read.
        final day = find
            .ancestor(
              of: find.byType(TenturaUnreadDot),
              matching: find.byType(Ink),
            )
            .first;
        final dot = inSurface(day, find.byType(TenturaUnreadDot));
        expect(inSurface(day, find.text('11')), findsOneWidget);
        expect(Theme.of(tester.element(dot)).brightness, theme.brightness);
        expectUnreadMarker(
          tester,
          dot,
          surfaces: [
            tester.element(day).tt.card,
            (tester.widget<Ink>(day).decoration! as BoxDecoration).color!,
          ],
        );
        await tester.tap(inSurface(news, find.text('Все')));
        await field.app.settle();
        final row = eventRow(news, 'Need tools');
        expect(row, findsOneWidget);
        expect(inSurface(row, find.byType(TenturaAvatar)), findsOneWidget);
        expect(inSurface(row, find.byType(TenturaUnreadDot)), findsNothing);
        await field.tester.drag(
          inSurface(row, find.text('Need tools')),
          const Offset(-140, 0),
        );
        await field.app.settle();
        await field.app.goBack();
        await field.app.settle();
        expect(find.byType(DashboardNetwork), findsOneWidget);
        expect(find.byType(TenturaUnreadDot), findsNothing);
      },
      arrange: (server) => server.parts =
          dashboardWire(viewerId: accountA.id)['constellationField']
              as Map<String, dynamic>,
      locale: const Locale('ru'),
      window: const Size(375, 667),
      theme: theme.brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
    );
    for (final inCarousel in [false, true]) {
      testWidgets(
        'Unread marker: Field Overview shows an accent new count in ${inCarousel ? 'the network carousel' : 'the news header'} in ${theme.brightness.name}',
        (tester) async {
          final session = FieldViewerSession(
            tester,
            overview: true,
            fieldResponse: dashboardWire,
          );
          await session.run(
            () async {
              final news = find.byType(DashboardNews);
              final owner = inCarousel ? find.byType(DashboardNetwork) : news;
              final l10n = L10n.of(session.context)!;
              final label = inCarousel ? l10n.dashboardNewCount('1') : '1';
              final badge = find.descendant(
                of: owner,
                matching: countBadgeWithLabel(label),
              );
              expect(tester.takeException(), isNull);
              expectUnreadMarker(
                tester,
                badge,
                label: label,
                surfaces: [session.context.tt.bg],
              );
            },
            compact: true,
            theme: theme,
          );
        },
      );
    }
  }
}

void main() {
  _serverNews();
  testWidgets(
    'wire → Overview: an unprefixed title and undo after the last event',
    (
      tester,
    ) async {
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponse: dashboardWire,
      );
      await session.run(() async {
        final cubit = session.context.read<FieldDashboardCubit>();
        final news = find.byType(DashboardNews);
        expect(
          find.descendant(of: news, matching: find.text('1')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: news,
            matching: find.text('Need tools', findRichText: true),
          ),
          findsOneWidget,
        );
        final needTools = find.descendant(
          of: news,
          matching: find.text('Need tools', findRichText: true),
        );
        await tester.ensureVisible(needTools);
        await tester.drag(needTools.hitTestable(), const Offset(-130, 0));
        await session.pump();
        expect(cubit.state.news, isEmpty);
        expect(news, findsNothing);
        await tester.tap(find.text(_undo));
        await session.pump();
        expect(cubit.state.news.single.id, 'req-a');
        expect(news, findsOneWidget);
      }, compact: true);
    },
  );

  testWidgets(
    'wire → Overview: compact author avatars, title and separate actions',
    (
      tester,
    ) async {
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponse: () => newsWire(viewerId: 'viewer'),
      );
      await session.run(() async {
        expectEventListRows(
          tester,
          find.byType(DashboardNews),
          russian: true,
          phoneDismiss: true,
        );
      }, compact: true);
    },
  );

  for (final fullPage in [false, true]) {
    final surface = fullPage ? 'full event list' : 'Overview preview';
    testWidgets(
      '$surface: dismiss by cross or either swipe and undo in place',
      (
        tester,
      ) async {
        final nav = registerFakeAppNavigator();
        const layout = Size(375, 667);
        final cubit = await _pumpNews(tester, fullPage: fullPage, size: layout);
        final original = [for (var i = 0; i < 8; i++) '$i', 'undated'];
        final news = find.byType(DashboardNews);
        List<String> ids() =>
            cubit.state.news.map((entry) => entry.id).toList();
        expect(ids(), original);
        if (!fullPage) {
          expect(inSurface(news, find.text('9')), findsOneWidget);
          _expectTitleOrder(tester, [0, 1, 2]);
          expect(_title(3), findsNothing);
        }
        for (final dx in [0.0, -130.0, 130.0]) {
          if (dx == 0) {
            await _dismissRow(tester, 1, layout);
          } else {
            await tester.drag(_title(1).hitTestable(), Offset(dx, 0));
            await tester.pumpAndSettle();
          }
          expect(nav.intents, isEmpty);
          expect(ids(), original.where((id) => id != '1').toList());
          expect(_title(1), findsNothing);
          _expectTitleOrder(tester, [0, 2, 3]);
          if (!fullPage) {
            expect(inSurface(news, find.text('9')), findsNothing);
            expect(inSurface(news, find.text('8')), findsOneWidget);
          }
          await tester.tap(find.text(_undo));
          await tester.pumpAndSettle();
          expect(nav.intents, isEmpty);
          expect(ids(), original);
          _expectTitleOrder(tester, [0, 1, 2]);
          if (!fullPage) {
            expect(inSurface(news, find.text('9')), findsOneWidget);
            expect(_title(3), findsNothing);
          }
        }
        final restoredAvatar = inSurface(
          eventRow(news, 'Собрать яблоки 1'),
          find.byType(TenturaAvatar),
        );
        expect(restoredAvatar.hitTestable(), findsOneWidget);
        await tester.tap(restoredAvatar);
        await tester.pumpAndSettle();
        expect(nav.intents.single, const NavIntent('openBeacon', {'id': '1'}));
      },
    );
  }

  testWidgets(
    'wire → Overview: mark all hides Events and undo restores the entire queue',
    (tester) async {
      final original = [for (var i = 0; i < 9; i++) 'req-$i'];
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponse: () {
          final response = dashboardWire();
          final field = response['constellationField'] as Map<String, dynamic>;
          final requests = field['requests'] as List<Map<String, dynamic>>;
          field['requests'] = [
            for (final (i, id) in original.indexed)
              {
                ...requests.single,
                'id': id,
                'title': 'Собрать яблоки $i',
                'startAt': dashboardMonday
                    .add(Duration(days: i))
                    .toUtc()
                    .toIso8601String(),
              },
          ];
          return response;
        },
      );
      await session.run(() async {
        final cubit = session.context.read<FieldDashboardCubit>();
        final news = find.byType(DashboardNews);
        final header = inSurface(news, find.byType(TenturaSectionHeader));
        final mark = inSurface(news, find.byTooltip(_markAll));
        expect(cubit.state.news.map((entry) => entry.id), original);
        expect(header, findsOneWidget);
        expect(inSurface(header, find.text('9')), findsOneWidget);
        expect(inSurface(news, _title(3)), findsNothing);
        await tester.tap(mark.hitTestable());
        await session.pump();
        expect(cubit.state.news, isEmpty);
        expect(header, findsNothing);
        expect(mark, findsNothing);
        expect(inSurface(news, _title(0)), findsNothing);
        expect(find.byType(DashboardNetwork), findsOneWidget);
        await tester.tap(find.text(_undo).hitTestable());
        await session.pump();
        expect(cubit.state.news.map((entry) => entry.id), original);
        _expectTitleOrder(tester, [0, 1, 2], within: news);
        expect(inSurface(news, _title(3)), findsNothing);
        expect(inSurface(header, find.text('9')), findsOneWidget);
        expect(inSurface(header, find.text('События')), findsOneWidget);
      }, compact: true);
    },
  );

  testWidgets(
    'full event list: mark all clears the queue and undo restores its order',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _pumpNews(tester, fullPage: true);
      final original = [for (var i = 0; i < 8; i++) '$i', 'undated'];
      final news = find.byType(DashboardNews);
      expect(cubit.state.news.map((entry) => entry.id), original);
      await tester.tap(find.byTooltip(_markAll));
      await tester.pumpAndSettle();
      expect(cubit.state.news, isEmpty);
      expect(_title(0), findsNothing);
      expect(find.text('Нет новых запросов'), findsOneWidget);
      expect(find.text('Вернуться к обзору').hitTestable(), findsOneWidget);
      await tester.tap(find.text(_undo));
      await tester.pumpAndSettle();
      expect(nav.intents, isEmpty);
      expect(cubit.state.news.map((entry) => entry.id), original);
      _expectTitleOrder(tester, [0, 1, 2]);
      expect(find.text('Вернуться к обзору'), findsNothing);
      expect(
        inSurface(
          eventRow(news, 'Собрать яблоки 0'),
          find.byType(TenturaAvatar),
        ),
        findsOneWidget,
        reason: 'Undo restores compact event rows, not the old Request tiles',
      );
    },
  );

  testWidgets(
    'desktop: preview in order, total, All only navigates, tap consumes just its ID',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _pumpNews(tester, size: const Size(1440, 900));
      expect(find.text('9'), findsOneWidget);
      expect(find.byType(TenturaDismissButton), findsNWidgets(3));
      expect(
        tester.getTopLeft(_title(0)).dy,
        lessThan(tester.getTopLeft(_title(1)).dy),
      );
      expect(
        tester.getTopLeft(_title(1)).dy,
        lessThan(tester.getTopLeft(_title(2)).dy),
      );
      expect(_title(3), findsNothing);
      await tester.tap(find.text('Все'));
      await tester.pumpAndSettle();
      expect(
        nav.intents.single,
        const NavIntent('openPath', {
          'path': '/home/constellation/overview/news',
        }),
      );
      expect(cubit.state.news, hasLength(9));
      await tester.tap(_title(1));
      await tester.pumpAndSettle();
      expect(nav.intents.last, const NavIntent('openBeacon', {'id': '1'}));
      expect(cubit.state.news.map((e) => e.id), [
        '0',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        'undated',
      ]);
      expect(find.text(_undo), findsNothing);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'close middle shifts rows and fills from below in 240ms; reduced=$reduced',
      (tester) async {
        const layout = Size(1440, 900);
        await _pumpNews(tester, reduceMotion: reduced, size: layout);
        final second = tester.getCenter(_title(1)).dy;
        final third = tester.getCenter(_title(2)).dy;
        await tester.tap(_eventDismiss(1, layout).hitTestable());
        await tester.pump();
        await tester.pump();
        expect(_title(1), findsNothing);
        expect(find.text('8'), findsOneWidget);
        if (!reduced) {
          await tester.pump(const Duration(milliseconds: 120));
          expect(
            tester.getCenter(_title(2)).dy,
            inExclusiveRange(second, third),
          );
          expect(tester.getCenter(_title(3)).dy, greaterThan(third));
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(tester.getCenter(_title(2)).dy, closeTo(second, 0.1));
        expect(tester.getCenter(_title(3)).dy, closeTo(third, 0.1));
      },
    );
  }

  testWidgets(
    'short drag cancels, both swipe directions dismiss without opening, only last undo survives',
    (tester) async {
      final nav = registerFakeAppNavigator();
      final cubit = await _pumpNews(tester);
      await tester.drag(_title(0), const Offset(45, 0));
      await tester.pumpAndSettle();
      expect(cubit.state.news, hasLength(9));
      await tester.drag(_title(0), const Offset(-130, 4));
      await tester.pumpAndSettle();
      expect(_title(0), findsNothing);
      await tester.drag(_title(1), const Offset(130, -4));
      await tester.pumpAndSettle();
      expect(_title(1), findsNothing);
      expect(find.text(_undo), findsOneWidget);
      await tester.tap(find.text(_undo));
      await tester.pumpAndSettle();
      expect(cubit.state.news.first.id, '1');
      expect(cubit.state.news, hasLength(8));
      expect(nav.intents, isEmpty);
    },
  );

  for (final full in [false, true]) {
    testWidgets(
      'narrow RU at 2x, vertical drag scrolls without opening or reading; page=$full',
      (tester) async {
        final nav = registerFakeAppNavigator();
        final cubit = await _pumpNews(
          tester,
          size: const Size(320, 667),
          scale: 2,
          fullPage: full,
        );
        final y = tester.getTopLeft(_title(1)).dy;
        await tester.drag(_title(1), const Offset(10, -110));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_title(1)).dy, lessThan(y));
        expect(cubit.state.news, hasLength(9));
        expect(nav.intents, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'mark all freezes hidden IDs too; new arrivals stay new, undo restores batch',
    (tester) async {
      final cubit = await _pumpNews(tester);
      await tester.tap(find.byTooltip(_markAll));
      expect(cubit.state.news, isEmpty);
      cubit.replaceField(
        dashboardField(
          requests: [dashboardRequest('later'), ...dashboardField().requests],
        ),
      );
      await tester.pumpAndSettle();
      expect(cubit.state.news.single.id, 'later');
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.text(_undo));
      await tester.pumpAndSettle();
      expect(cubit.state.news, hasLength(10));
      expect(find.text('10'), findsOneWidget);
    },
  );

  testWidgets(
    'full list omits Request tiles and metadata, scrolls to undated, and expires undo',
    (tester) async {
      final cubit = await _pumpNews(tester, fullPage: true);
      expect(find.byType(BeaconIdentityTile), findsNothing);
      expect(find.textContaining('10:00 · Сад «Росток»'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Собрать яблоки undated'),
        150,
        scrollable: find.byType(Scrollable),
      );
      await tester.pumpAndSettle();
      expect(find.text('Собрать яблоки undated').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip(_markAll));
      await tester.pumpAndSettle();
      expect(cubit.state.news, isEmpty);
      expect(find.text('Нет новых запросов'), findsOneWidget);
      expect(find.text('Вернуться к обзору'), findsOneWidget);
      expect(find.byTooltip(_markAll), findsNothing);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(milliseconds: 6500),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(find.text(_undo), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(_undo), findsNothing);
    },
  );

  testWidgets(
    'failed write rolls back, Retry dismisses the same request and offers undo',
    (tester) async {
      final store = DashboardMemoryStore()..fail = true;
      final cubit = await _pumpNews(tester, store: store, fullPage: true);
      await _dismissRow(tester, 1, const Size(375, 667));
      expect(cubit.state.news, hasLength(9));
      expect(find.text('Не удалось сохранить отметки'), findsOneWidget);
      store.fail = false;
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(_title(1), findsNothing);
      expect(store.accounts['viewer'], {'1'});
      expect(find.text(_undo), findsOneWidget);
    },
  );

  testWidgets('failed undo restores the same batch for retry', (tester) async {
    final store = DashboardMemoryStore();
    final cubit = await _pumpNews(tester, store: store);
    await tester.tap(find.byTooltip(_markAll));
    await tester.pumpAndSettle();
    expect(store.accounts['viewer'], hasLength(9));
    store.fail = true;
    await tester.tap(find.text(_undo));
    await tester.pumpAndSettle();
    expect(cubit.state.news, isEmpty);
    store.fail = false;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(cubit.state.news, hasLength(9));
    expect(store.accounts['viewer'], isEmpty);
  });

  testWidgets('keyboard opens the focused request on All', (tester) async {
    final nav = registerFakeAppNavigator();
    final cubit = await _pumpNews(tester, fullPage: true);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(nav.intents.single, const NavIntent('openBeacon', {'id': '0'}));
    expect(cubit.state.news.first.id, '1');
  });

  testWidgets('phone Events preview hides the close icon but keeps swipe', (
    tester,
  ) async {
    await _pumpNews(tester);
    final row = eventRow(find.byType(DashboardNews), 'Собрать яблоки 1');
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.close)),
      findsNothing,
    );
    await _dismissRow(tester, 1, const Size(375, 667));
    expect(row, findsNothing);
  });

  testWidgets('desktop Events preview keeps close controls', (tester) async {
    await _pumpNews(tester, size: const Size(1440, 900));
    final close = find.descendant(
      of: eventRow(find.byType(DashboardNews), 'Собрать яблоки 1'),
      matching: find.byType(TenturaDismissButton),
    );
    expect(close, findsOneWidget);
    expect(
      tester.getSize(close).shortestSide,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
  });

  testWidgets('keyboard and semantics expose separate open and close actions', (
    tester,
  ) async {
    final nav = registerFakeAppNavigator();
    final cubit = await _pumpNews(tester, size: const Size(1440, 900));
    expect(
      tester.getSemantics(find.byTooltip(_markAll)),
      isSemantics(isButton: true, hasTapAction: true, tooltip: _markAll),
    );
    for (final label in [
      'Новый запрос · Собрать яблоки 0',
      '$_read: Собрать яблоки 0',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        isSemantics(isButton: true, hasTapAction: true),
      );
    }
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(cubit.state.news.first.id, '1');
    expect(nav.intents, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(cubit.state.news.first.id, '2');
  });
}

void _expectTitleOrder(
  WidgetTester tester,
  List<int> titles, {
  Finder? within,
}) {
  final positions = [
    for (final i in titles)
      tester
          .getTopLeft(within == null ? _title(i) : inSurface(within, _title(i)))
          .dy,
  ];
  for (var i = 1; i < positions.length; i++) {
    expect(positions[i], greaterThan(positions[i - 1]));
  }
}

void _serverNews() {
  queueTest(
    'the fourth event fills a dismissal while the next spare loads only once',
    (field, peer) async {
      final gate = peer.holdWrite = Completer<void>();
      final page = peer.holdPage = Completer<void>();
      field.preview(5, 3, ['Сад', 'Сарай', 'Книги']);
      expect(peer.cursors, isEmpty);
      await field.dismiss(1);
      field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
      expect(peer.cursors, [nextPage]);
      page.complete();
      await field.app.settle();
      await field.dismiss(1);
      field.preview(3, 3, ['Сад', 'Деревья', 'Инструменты']);
      expect(peer.cursors, [nextPage]);
      expect(peer.commands, [readOne]);
      gate.complete();
      await field.app.settle();
      expect(peer.commands, [readOne, readOne]);
    },
    rows: mixedEvents(),
    pageSize: 4,
  );

  for (final failOnce in [false, true]) {
    queueTest(
      'Events All ${failOnce ? 'retries the failed cursor' : 'continues in server order'} and keeps its offset after reading on page two',
      (field, peer) async {
        final tester = field.tester;
        peer.rejectPage = failOnce;
        await field.tapQueue(allEvents);
        final dashboard = tester
            .element(eventsPanel)
            .read<FieldDashboardCubit>();
        final scroll = inSurface(eventsPanel, find.byType(Scrollable)).first;
        ScrollPosition position() =>
            tester.state<ScrollableState>(scroll).position;
        // Each Request occurs once in this feed. Check the order by Request
        // and the independent event key on the actual dismissal command.
        Iterable<String> requestIds() =>
            dashboard.state.news.map((event) => event.beaconId);
        final order = peer.rows.map((row) => row['beaconId']).toList();
        expect(requestIds(), order.take(150));
        expect(dashboard.state.totalUnread, 160);
        expect(peer.cursors, isEmpty);
        Future<void> end() async {
          position().jumpTo(position().maxScrollExtent);
          await field.app.settle();
        }

        await end();
        if (failOnce) {
          expect(peer.cursors, [nextPage]);
          expect(requestIds(), order.take(150));
          expect(dashboard.state.totalUnread, 160);
          expect(eventText('Заявка 149'), findsOneWidget);
          position().jumpTo(0);
          await field.app.settle();
          peer.rejectPage = false;
          await end();
        }
        final expected = [nextPage, if (failOnce) nextPage];
        expect(peer.cursors, expected);
        expect(requestIds(), order);
        expect(dashboard.state.totalUnread, 160);
        expect(peer.writes, isEmpty);
        await end();
        expect(eventText('Заявка 159').hitTestable(), findsOneWidget);
        // Stay away from the clamp at the very bottom when the list shrinks.
        position().jumpTo(position().maxScrollExtent - 170);
        await field.app.settle();
        final dismiss = inSurface(
          eventRow(eventsPanel, 'Заявка 154'),
          find.byType(TenturaDismissButton),
        );
        final offset = position().pixels;
        expect(offset, greaterThan(0));
        await tester.tap(dismiss.hitTestable());
        await field.app.settle();
        expect(peer.commands, [readOne]);
        expect(argument(peer.writes.single, 'eventKey'), peer.rows[154]['key']);
        order.removeAt(154);
        expect(requestIds(), order);
        expect(dashboard.state.totalUnread, 159);
        expect(eventText('Заявка 154'), findsNothing);
        expect(position().pixels, closeTo(offset, 0.1));
        expect(eventText('Заявка 155'), findsOneWidget);
      },
      rows: [
        for (var i = 0; i < 160; i++)
          dashboardEvent('item-$i', title: 'Заявка $i'),
      ],
      requests: [onMonday('item-0', 'Заявка 0')],
    );
  }

  for (final action in ['X', 'double check', 'event', 'agenda']) {
    queueTest(
      'two taps before a frame on $action act once',
      (field, peer) async {
        if (action == 'X') {
          final gate = peer.holdWrite = Completer<void>();
          await field.tapQueue(crossAt(1), twice: true);
          field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
          final refill = peer.cursors.toList();
          gate.complete();
          await field.app.settle();
          expect(peer.commands, [readOne]);
          expect(argument(peer.writes.single, 'eventKey'), peer.rows[1]['key']);
          field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
          expect(refill, [nextPage]);
        } else if (action == 'double check') {
          final scope = peer.lastSelection;
          final gate = peer.holdWrite = Completer<void>();
          await field.tapQueue(markQueue, twice: true);
          final pending = field.dashboard.state;
          gate.complete();
          await field.app.settle();
          expect(peer.commands, [readAll]);
          expect(argument(peer.writes.single, 'selection'), scope);
          field.preview(0, 0, []);
          await field.tapQueue(undoButton);
          field.preview(5, 3, ['Сад', 'Сарай', 'Книги']);
          expect(peer.commands, [readAll, undoRead]);
          expect([pending.totalUnread, pending.newCount], [0, 0]);
        } else {
          final target = action == 'event'
              ? eventText('Сад')
              : inSurface(find.byType(CalendarAgenda), find.text('Сад'));
          await field.openDetails(target, 'garden', peer, twice: true);
          field.preview(4, 2, ['Сарай', 'Книги', 'Деревья']);
        }
      },
      rows: mixedEvents(),
      pageSize: 4,
    );
  }

  for (final reduced in [false, true]) {
    queueTest(
      'middle dismissal ${reduced ? 'moves immediately with reduced motion' : 'closes the gap in 240 ms'} and offers Undo for 6.5 seconds while refilling',
      (field, peer) async {
        final tester = field.tester;
        if (reduced) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          await field.app.settle();
        }
        final gate = peer.holdWrite = Completer<void>();
        final y2 = tester.getTopLeft(eventRows.at(1)).dy;
        final y3 = tester.getTopLeft(eventRows.at(2)).dy;
        final clock = tester.binding.clock;
        final start = clock.now();
        Future<void> pumpUntil(Duration elapsed) async {
          final remaining = elapsed - clock.now().difference(start);
          expect(remaining.isNegative, isFalse);
          await tester.pump(remaining);
        }

        await tester.tap(crossAt(1));
        await tester.pump();
        field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
        if (!reduced) {
          await tester.pump(const Duration(milliseconds: 120));
          expect(
            tester.getTopLeft(eventRows.at(1)).dy,
            inExclusiveRange(y2, y3),
          );
          expect(tester.getTopLeft(eventRows.at(2)).dy, greaterThan(y3));
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(tester.getTopLeft(eventRows.at(1)).dy, closeTo(y2, 0.1));
        expect(tester.getTopLeft(eventRows.at(2)).dy, closeTo(y3, 0.1));
        await field.app.settle();
        final refill = peer.cursors.toList();
        gate.complete();
        await field.app.settle();
        await pumpUntil(const Duration(seconds: 6));
        expect(undoButton.hitTestable(), findsOneWidget);
        await pumpUntil(const Duration(seconds: 7));
        // Let the exit animation finish after the timer expires.
        await tester.pumpAndSettle();
        expect(undoButton, findsNothing);
        expect(refill, [nextPage]);
      },
      rows: mixedEvents(),
      pageSize: 4,
    );
  }

  for (final size in [queueWide, queuePhone]) {
    queueTest(
      'Events All at $size keeps the title, total, row dismissal and mark all usable',
      (field, peer) async {
        final tester = field.tester;
        await field.tapQueue(allEvents);
        expect(pushedDashboard, findsOneWidget);
        expect(
          inSurface(eventsPanel, find.textContaining('События')).hitTestable(),
          findsOneWidget,
        );
        expect(markQueue.hitTestable(), findsOneWidget);
        await field.bring(eventText(longTitle));
        expect(eventText('Сарай'), findsOneWidget);
        expect(eventText('Книги'), findsOneWidget);
        int visibleTotal(int count) => inSurface(
          eventsPanel,
          find.textContaining(
            RegExp('(?<![0-9])$count(?![0-9])'),
            findRichText: true,
          ),
        ).hitTestable().evaluate().length;
        final total = visibleTotal(5);
        expect(tester.takeException(), isNull);
        await field.dismiss(1);
        expect(eventText('Сарай'), findsNothing);
        expect(peer.commands, [readOne]);
        expect(argument(peer.writes.single, 'eventKey'), peer.rows[1]['key']);
        final after = visibleTotal(4);
        await field.tapQueue(markQueue);
        expect(eventRows, findsNothing);
        expect(peer.commands, [readOne, readAll]);
        expect(undoButton.hitTestable(), findsOneWidget);
        await field.app.goBack();
        expect(undoButton, findsNothing);
        field.preview(0, 0, []);
        expect(tester.takeException(), isNull);
        expect(
          [total, after],
          [1, 1],
          reason: 'Visible Events All count before and after the dismissal',
        );
      },
      rows: mixedEvents(firstTitle: longTitle),
      window: size,
    );
  }
}
