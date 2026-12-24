import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_day_header.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';

import '../../../../support/phone_surface.dart';
import '../../../inbox/activity_stream_test_support.dart';
import '../../../inbox/inbox_case_test.dart' show FakeInboxRepository;

Future<void> _pump(WidgetTester tester, Locale locale, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(child: Scaffold(body: child)),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(initializeDateFormatting);

  testWidgets(
    'Notification history renders both same-day receipts under a single heading',
    (tester) async {
      final now = DateTime.now();
      final boot = await bootActivityStream(
        inboxRepo: FakeInboxRepository(),
        attentionRepo: ActivityTestAttentionRepo(
          firstPage: [
            activityTestReceipt(id: 'history-first', createdAt: now),
            activityTestReceipt(
              id: 'history-second',
              createdAt: DateTime(now.year, now.month, now.day),
            ),
          ],
        ),
        destinationId: AttentionFeedDestinationId.history,
      );
      addTearDown(boot.dispose);
      await pumpActivityStream(
        tester,
        boot: boot,
        body: const UpdatesFeedPane(),
      );

      final rows = find.byType(UpdatesFeedTile);
      expect(rows, findsNWidgets(2));
      expect(
        tester.widgetList<UpdatesFeedTile>(rows).map((tile) => tile.receipt.id),
        ['history-first', 'history-second'],
      );
      expect(
        tester
            .widgetList<UpdatesFeedTile>(rows)
            .every((tile) => !tile.activityRow),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      final heading = find.byType(UpdatesFeedDayHeader);
      expect(heading, findsOneWidget);
      expect(
        find.descendant(of: heading, matching: find.text('Today')),
        findsOneWidget,
      );
    },
  );

  for (final language in ['en', 'ru']) {
    final locale = Locale(language);
    final l10n = lookupL10n(locale);
    for (final (offset, description, relativeLabel) in [
      (0, 'today', l10n.beaconRoomDateToday),
      (-1, 'yesterday', l10n.beaconRoomDateYesterday),
      (-8, 'an older date', null),
    ]) {
      testWidgets(
        'an isolated Updates day heading exposes the label for $description in $language',
        (tester) async {
          await usePhoneSurface(tester);
          final now = DateTime.now();
          final day = DateTime(now.year, now.month, now.day + offset);
          final label =
              relativeLabel ??
              formatScheduleDate(day, localeName: language, now: now);
          await _pump(tester, locale, UpdatesFeedDayHeader(day: day));

          final sharedHeader = find.descendant(
            of: find.byType(UpdatesFeedDayHeader),
            matching: find.byType(TenturaSectionHeader),
          );
          expect(sharedHeader, findsOneWidget);
          final title = find.descendant(
            of: sharedHeader,
            matching: find.text(label),
          );
          expect(title, findsOneWidget);
          final node = tester.getSemantics(title);
          expect(node.label, label);
          expect(
            node.getSemanticsData().flagsCollection.isHeader,
            isTrue,
          );
        },
      );
    }
  }
}
