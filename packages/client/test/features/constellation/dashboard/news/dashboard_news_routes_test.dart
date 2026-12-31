import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../../../../support/statement_app_harness.dart';
import 'news_expectations.dart';

const _newsPath = '/home/constellation/overview/news';
const _longTitle =
    'Помочь организовать встречу соседей и отремонтировать оборудование '
    'для сада, которым каждый день пользуются жители нашего района';

Map<String, dynamic> _wireParts() =>
    newsWire(viewerId: accountA.id)['constellationField']
        as Map<String, dynamic>;

Future<Finder> _openNews(FieldJourney field, String allLabel) async {
  final all = inSurface(find.byType(DashboardNews), find.text(allLabel));
  expect(all.hitTestable(), findsOneWidget);
  await field.tester.tap(all);
  await field.app.until(
    'the Events list opens',
    () => field.app.address == _newsPath,
  );
  await field.app.settle();
  final page = find.byType(FieldDashboardScreen);
  expect(page, findsOneWidget);
  return page;
}

void main() {
  for (final (language, window, title, oldTitle, all) in [
    ('ru', const Size(375, 667), 'События', 'Новое', 'Все'),
    ('en', const Size(1440, 900), 'Events', 'New', 'All'),
  ]) {
    fieldTest(
      '$language Overview and All use the Events heading',
      (field) async {
        await field.showOverview();
        final header = inSurface(
          find.byType(DashboardNews),
          find.byType(TenturaSectionHeader),
        );
        final previewTitles = (
          current: inSurface(header, find.text(title)).evaluate().length,
          old: inSurface(header, find.text(oldTitle)).evaluate().length,
        );
        final page = await _openNews(field, all);
        final topBar = inSurface(page, find.byType(TenturaTopBar));
        expect(inSurface(topBar, find.text(title)), findsOneWidget);
        expect(inSurface(topBar, find.text(oldTitle)), findsNothing);
        expect(previewTitles, (current: 1, old: 0));
      },
      locale: Locale(language),
      window: window,
      arrange: (server) => server.parts = _wireParts(),
    );

    fieldTest(
      '$language full Events list shows compact author avatars, title and separate actions',
      (field) async {
        await field.showOverview();
        final page = await _openNews(field, all);
        expectCompactEvents(
          field.tester,
          inSurface(page, find.byType(DashboardNews)),
          russian: language == 'ru',
        );
      },
      locale: Locale(language),
      window: window,
      arrange: (server) => server.parts = _wireParts(),
    );
  }

  for (final (width, window) in [
    ('tablet', const Size(720, 900)),
    ('wide', const Size(1440, 900)),
  ]) {
    fieldTest(
      '$width Overview shows compact author avatars, title and separate actions',
      (field) async {
        await field.showOverview();
        expectCompactEvents(
          field.tester,
          find.byType(DashboardNews),
          russian: false,
        );
      },
      window: window,
      arrange: (server) => server.parts = _wireParts(),
    );
  }

  fieldTest(
    'tablet full Events list shows compact author avatars, title and separate actions',
    (field) async {
      await field.showOverview();
      final page = await _openNews(field, 'All');
      expectCompactEvents(
        field.tester,
        inSurface(page, find.byType(DashboardNews)),
        russian: false,
      );
    },
    window: const Size(720, 900),
    arrange: (server) => server.parts = _wireParts(),
  );

  fieldTest(
    'large Russian text keeps long-event dismiss controls on screen',
    (field) async {
      final tester = field.tester;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await field.showOverview();
      final overview = find.byType(FieldOverview);
      final preview = inSurface(overview, find.byType(DashboardNews));
      final network = inSurface(overview, find.byType(DashboardNetwork));
      final newsTitle = inSurface(
        preview,
        find.text('События'),
      ).evaluate().length;
      final networkTitle = inSurface(
        network,
        find.text('Запросы'),
      ).evaluate().length;
      final networkAll = inSurface(network, find.text('Все 2+'));
      expect(networkAll, findsOneWidget);
      await tester.ensureVisible(networkAll);
      await field.app.settle();
      expect(networkAll.hitTestable(), findsOneWidget);
      final previewAll = inSurface(preview, find.text('Все'));
      await tester.ensureVisible(previewAll);
      await field.app.settle();
      final cubit = tester.element(overview).read<FieldDashboardCubit>();

      Future<void> checkDismiss(Finder news) async {
        expect(
          MediaQuery.textScalerOf(tester.element(news)).scale(10),
          closeTo(13, .001),
        );
        expect(tester.takeException(), isNull);
        expect(
          inSurface(
            news,
            find.byTooltip('Отметить всё прочитанным'),
          ).hitTestable(),
          findsOneWidget,
        );
        Finder closeFor(String title) => inSurface(
          eventRow(news, title),
          find.byType(TenturaDismissButton),
        );
        // Check the short row as well, then leave the long row in reach.
        for (final title in [unknownAuthorTitle, _longTitle]) {
          final close = closeFor(title);
          expect(close, findsOneWidget);
          await tester.ensureVisible(close);
          await field.app.settle();
          expect(tester.takeException(), isNull);
          expect(eventRow(news, title).hitTestable(), findsOneWidget);
          expect(
            inSurface(eventRow(news, title), find.byIcon(Icons.close)),
            findsNothing,
          );
          expect(
            inSurface(
              eventRow(news, title),
              find.bySemanticsLabel('Отметить прочитанным: $title'),
            ),
            findsOneWidget,
          );
          final rect = tester.getRect(close);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(375));
        }
        activateEventDismiss(tester, eventRow(news, _longTitle), _longTitle);
        await field.app.settle();
        expect(cubit.state.news.map((entry) => entry.id), ['req-without-peer']);
        await tester.tap(find.text('Отменить'));
        await field.app.settle();
        expect(eventRow(news, _longTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      await checkDismiss(preview);
      await tester.ensureVisible(previewAll);
      await field.app.settle();
      final page = await _openNews(field, 'Все');
      final list = inSurface(page, find.byType(DashboardNews));
      await checkDismiss(list);
      expect(inSurface(page, find.text('События')), findsOneWidget);
      expect(newsTitle, 1);
      expect(networkTitle, 1);
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    arrange: (server) {
      final parts = _wireParts();
      (parts['requests'] as List<Map<String, dynamic>>).first['title'] =
          _longTitle;
      server.parts = parts;
    },
  );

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
