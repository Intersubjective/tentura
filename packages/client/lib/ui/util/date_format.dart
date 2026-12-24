import 'package:intl/intl.dart';

final _fmtHmByLocale = <String?, DateFormat>{};

/// Display-only formatters: always render the viewer's local wall-clock
/// time, regardless of whether [dateTime] is UTC or already local
/// (`.toLocal()` on an already-local value is a no-op). Do not bypass these
/// with a raw `DateFormat` call on an unconverted `DateTime` — that was the
/// bug behind issue #112's beacon_tile/inbox_item_tile/HUD-composer leaks.
///
/// #450: a day in the app language ([locale] is `L10n.localeName`), with
/// its weekday — «Sat, Oct 17» / «сб, 17 окт.» — and the year only when it
/// is not this year. Never a numeric `M/d/y` (or `d.M.y`) date.
String dateFormatDay(
  DateTime? dateTime, {
  required String locale,
  DateTime? now,
}) {
  if (dateTime == null) return '';
  final local = dateTime.toLocal();
  final thisYear = local.year == (now ?? DateTime.now()).toLocal().year;
  return thisYear
      ? formatShortWeekdayDate(local, locale: locale)
      : DateFormat.yMMMEd(locale).format(local);
}

/// Time as `Hm` in [locale] (pass `L10n.localeName`, #670); null keeps the
/// process default locale.
String timeFormatHm(DateTime? dateTime, {String? locale}) => dateTime == null
    ? ''
    : _fmtHmByLocale
          .putIfAbsent(locale, () => DateFormat.Hm(locale))
          .format(dateTime.toLocal());

/// Month and day in the viewer's time zone, with no year.
String formatShortDate(DateTime date, {required String locale}) =>
    DateFormat.MMMd(locale).format(date.toLocal());

/// Day then abbreviated month in the viewer's time zone (e.g. 4 Dec).
String formatDayShortMonth(DateTime date, {required String locale}) =>
    DateFormat('d MMM', locale).format(date.toLocal());

/// Month, day and 24-hour time, with no year.
String formatShortDateTime(DateTime date, {required String locale}) =>
    DateFormat.MMMd(locale).add_Hm().format(date.toLocal());

String formatDateWithYear(DateTime date, {required String locale}) =>
    DateFormat.yMMMd(locale).format(date.toLocal());

/// Date with year and the locale's preferred clock (e.g. AM/PM in English).
String formatDateWithYearAndTime(DateTime date, {required String locale}) =>
    DateFormat.yMMMd(locale).add_jm().format(date.toLocal());

String formatMonthWithYear(DateTime date, {required String locale}) =>
    DateFormat.yMMM(locale).format(date.toLocal());

/// Full weekday, month and day, with no year.
String formatWeekdayDate(DateTime date, {required String locale}) =>
    DateFormat.EEEE(locale).add_MMMd().format(date.toLocal());

/// Abbreviated weekday, month and day, regardless of year.
String formatShortWeekdayDate(DateTime date, {required String locale}) =>
    DateFormat.MMMEd(locale).format(date.toLocal());

/// Whether two instants fall on the same calendar day in the viewer's zone.
bool isSameLocalDay(DateTime first, DateTime second) {
  final a = first.toLocal();
  final b = second.toLocal();
  return a.year == b.year && a.month == b.month && a.day == b.day;
}
