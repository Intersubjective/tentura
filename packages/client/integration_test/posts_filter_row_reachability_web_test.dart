import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:web/web.dart' as web;

import '../test/features/inbox/posts_filter_row_expectations.dart';
import '../test/features/inbox/posts_tab_wire_test_support.dart';
import '../test/support/typography_expectations.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chrome: touch reveals and selects Archived on a narrow phone', (
    tester,
  ) async {
    const size = Size(320, 568);
    if (web.window.innerWidth != size.width ||
        web.window.innerHeight != size.height) {
      // The standard driver sets the actual Chrome viewport, including when
      // this file runs as part of the default (desktop-sized) browser batch.
      await tester.pumpWidget(const SizedBox.shrink());
      await binding
          .takeScreenshot('request-phone-viewport', {
            'width': size.width.toInt(),
            'height': size.height.toInt(),
          })
          .timeout(const Duration(seconds: 10));
      await tester.pump();
    }
    expect(web.window.innerWidth, size.width);
    expect(web.window.innerHeight, size.height);
    await tester.runAsync(loadBundledBodyFont);
    final measuredRows = <PostsFilterRowProbe>[];
    for (final (locale, labels) in [
      (const Locale('en'), ['Active', 'Mine', 'Drafts', 'Archived']),
      (const Locale('ru'), ['Активные', 'Мои', 'Черновики', 'Архив']),
    ]) {
      await withPostsTab(
        tester,
        size: size,
        locale: locale,
        wire: oneDraftPostsWire(),
        body: (h) async {
          final row = PostsFilterRowProbe(tester, labels);
          final archived = labels.last;
          expect(selectedPostsChip(labels.first), findsOneWidget);
          expect(postsDraftBadge(labels[2], count: 1), findsOneWidget);
          expect(postRowWith(activeFilterFixturePost), findsOneWidget);
          expect(find.text(archivedFilterFixturePost), findsNothing);
          row.recordFades(
            'narrow Chrome at the start (${locale.languageCode})',
          );
          final before = row.vertical.pixels;
          await row.dragToEdge(end: true);
          row
            ..expectVisible(archived)
            ..recordFades('narrow Chrome at the end (${locale.languageCode})');
          await tester.tap(row.chip(archived).hitTestable());
          await settlePostsTab(tester);
          expect(h.cubit.state.filter, PostsFilter.archived);
          expect(selectedPostsChip(archived), findsOneWidget);
          expect(postRowWith(archivedFilterFixturePost), findsOneWidget);
          expect(find.text(activeFilterFixturePost), findsNothing);
          row.expectVisible(archived);
          expect(row.vertical.pixels, before);
          expect(tester.takeException(), isNull);
          measuredRows.add(row);
        },
      );
    }
    for (final row in measuredRows) {
      row.expectRecordedFades();
    }
  });
}
