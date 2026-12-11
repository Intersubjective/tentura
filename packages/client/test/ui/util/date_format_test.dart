import 'package:intl/intl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:flutter/widgets.dart' show Locale;
import 'package:tentura/features/beacon_plan/ui/util/plan_presenter.dart';
import 'package:tentura/features/beacon_view/ui/message/beacon_status_messages.dart';
import 'package:tentura/features/forward_candidate_context/ui/widget/forward_candidate_context_sheet_presenter.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' as dates;

// Literal output captured from the legacy Intl skeletons, in this order:
// MMMd, MMMd+Hm, yMMMd, yMMM, EEEE+MMMd, Hm, MMMEd.
const _expected = {
  'en': [
    [
      'Oct 17',
      'Oct 17 23:59',
      'Oct 17, 2025',
      'Oct 2025',
      'Friday Oct 17',
      '23:59',
      'Fri, Oct 17',
    ],
    [
      'Oct 18',
      'Oct 18 00:00',
      'Oct 18, 2025',
      'Oct 2025',
      'Saturday Oct 18',
      '00:00',
      'Sat, Oct 18',
    ],
    [
      'Dec 31',
      'Dec 31 23:59',
      'Dec 31, 2025',
      'Dec 2025',
      'Wednesday Dec 31',
      '23:59',
      'Wed, Dec 31',
    ],
    [
      'Jan 1',
      'Jan 1 00:00',
      'Jan 1, 2026',
      'Jan 2026',
      'Thursday Jan 1',
      '00:00',
      'Thu, Jan 1',
    ],
    [
      'Nov 21',
      'Nov 21 18:07',
      'Nov 21, 2035',
      'Nov 2035',
      'Wednesday Nov 21',
      '18:07',
      'Wed, Nov 21',
    ],
    [
      'Oct 17',
      'Oct 17 23:59',
      'Oct 17, 2026',
      'Oct 2026',
      'Saturday Oct 17',
      '23:59',
      'Sat, Oct 17',
    ],
  ],
  'ru': [
    [
      '17 окт.',
      '17 окт. 23:59',
      '17 окт. 2025\u202fг.',
      'окт. 2025\u202fг.',
      'пятница 17 окт.',
      '23:59',
      'пт, 17 окт.',
    ],
    [
      '18 окт.',
      '18 окт. 00:00',
      '18 окт. 2025\u202fг.',
      'окт. 2025\u202fг.',
      'суббота 18 окт.',
      '00:00',
      'сб, 18 окт.',
    ],
    [
      '31 дек.',
      '31 дек. 23:59',
      '31 дек. 2025\u202fг.',
      'дек. 2025\u202fг.',
      'среда 31 дек.',
      '23:59',
      'ср, 31 дек.',
    ],
    [
      '1 янв.',
      '1 янв. 00:00',
      '1 янв. 2026\u202fг.',
      'янв. 2026\u202fг.',
      'четверг 1 янв.',
      '00:00',
      'чт, 1 янв.',
    ],
    [
      '21 нояб.',
      '21 нояб. 18:07',
      '21 нояб. 2035\u202fг.',
      'нояб. 2035\u202fг.',
      'среда 21 нояб.',
      '18:07',
      'ср, 21 нояб.',
    ],
    [
      '17 окт.',
      '17 окт. 23:59',
      '17 окт. 2026\u202fг.',
      'окт. 2026\u202fг.',
      'суббота 17 окт.',
      '23:59',
      'сб, 17 окт.',
    ],
  ],
};

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  final fixtures = [
    ('a minute before midnight', DateTime(2025, 10, 17, 23, 59)),
    ('midnight on the next day', DateTime(2025, 10, 18)),
    ('the last minute of 2025', DateTime(2025, 12, 31, 23, 59)),
    ('the first minute of 2026', DateTime(2026)),
    ('a future year', DateTime(2035, 11, 21, 18, 7)),
    (
      'the same month and day in a different year',
      DateTime(2026, 10, 17, 23, 59),
    ),
  ];

  for (final MapEntry(key: locale, value: labels) in _expected.entries) {
    group(locale, () {
      for (final (i, (description, date)) in fixtures.indexed) {
        final legacy = <DateFormat Function()>[
          () => DateFormat.MMMd(locale),
          () => DateFormat.MMMd(locale).add_Hm(),
          () => DateFormat.yMMMd(locale),
          () => DateFormat.yMMM(locale),
          () => DateFormat.EEEE(locale).add_MMMd(),
          () => DateFormat.Hm(locale),
          () => DateFormat.MMMEd(locale),
        ];
        final formats = <String, String Function(DateTime)>{
          'month and day': (d) => dates.formatShortDate(d, locale: locale),
          'month, day and time': (d) =>
              dates.formatShortDateTime(d, locale: locale),
          'month, day and year': (d) =>
              dates.formatDateWithYear(d, locale: locale),
          'month and year': (d) => dates.formatMonthWithYear(d, locale: locale),
          'full weekday, month and day': (d) =>
              dates.formatWeekdayDate(d, locale: locale),
          '24-hour time': (d) => dates.timeFormatHm(d, locale: locale),
          'abbreviated weekday, month and day': (d) =>
              dates.formatShortWeekdayDate(d, locale: locale),
        };
        test('feature date copy for $description', () {
          final wire = date.toUtc();
          final l10n = lookupL10n(Locale(locale));
          expect(planTime(wire, locale), labels[i][5]);
          expect(planDayLabel(wire, locale), labels[i][6]);
          expect(
            forwardCandidateSheetJoinedLabel(
              l10n: l10n,
              joinedAt: wire,
              now: DateTime(2040),
            ),
            l10n.forwardCandidateMemberSinceShort(labels[i][3]),
          );
          final message = ReviewExtendedMessage(wire);
          expect(
            locale == 'en' ? message.toEn : message.toRu,
            '${locale == 'en' ? 'Deadline extended to' : 'Срок продлён до'} ${labels[i][1]}',
          );
        });
        test('year, month, day and locale-preferred time for $description', () {
          expect(
            dates.formatDateWithYearAndTime(date.toUtc(), locale: locale),
            DateFormat.yMMMd(locale).add_jm().format(date),
          );
        });
        for (final (shape, format) in formats.entries.indexed) {
          test('${format.key} preserves its label for $description', () {
            final expected = legacy[shape]().format(date);
            expect(expected, labels[i][shape], reason: 'legacy label literal');
            // API timestamps are UTC; the display uses the local calendar.
            expect(format.value(date), expected);
            expect(format.value(date.toUtc()), expected);
          });
        }
      }
    });
  }
}
