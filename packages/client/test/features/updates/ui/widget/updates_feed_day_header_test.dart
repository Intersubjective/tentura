import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_day_header.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';

import '../../../../support/phone_surface.dart';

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
              (relativeLabel ??
                      formatScheduleDate(day, localeName: language, now: now))
                  .toUpperCase();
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
