import 'package:tentura/ui/l10n/l10n.dart';

import 'date_format.dart';

/// The wording, independent of how days are counted.
enum RelativeTimeStyle { compact, spoken, ago, presence }

/// Minute and hour buckets always use elapsed time. This choice controls the
/// displayed day count (after 24 hours) and the one-week date cutoff.
enum RelativeDayBasis {
  elapsed,
  calendar,
  calendarWithElapsedCutoff,
}

/// An age under a week, otherwise a date. By default this is the short card
/// age (#189), followed by the weekday date (#450/#609). [dateShape] can
/// override that date using the viewer's local timestamp.
String relativeOrDate({
  required DateTime when,
  required DateTime now,
  required L10n l10n,
  RelativeTimeStyle style = RelativeTimeStyle.compact,
  RelativeDayBasis dayBasis = RelativeDayBasis.elapsed,
  String Function(DateTime localWhen)? dateShape,
  String Function(String age)? relativeLabel,
}) {
  final localWhen = when.toLocal();
  final elapsed = now.difference(localWhen);
  late final calendarDays = _calendarDaysBetween(localWhen, now);
  final weekDays = dayBasis == RelativeDayBasis.calendar
      ? calendarDays
      : elapsed.inDays;
  if (weekDays >= 7) {
    return dateShape?.call(localWhen) ??
        dateFormatDay(localWhen, locale: l10n.localeName, now: now);
  }
  final age = _formatRelativeAge(
    elapsed,
    l10n,
    style,
    days: () =>
        dayBasis == RelativeDayBasis.elapsed ? elapsed.inDays : calendarDays,
  );
  return relativeLabel?.call(age) ?? age;
}

/// "Just now", then minutes, hours or calendar days, with no date cutoff.
String compactRelativeTimeAgo({
  required DateTime when,
  required DateTime now,
  required L10n l10n,
}) => _relativeTimeAgo(when, now, l10n, RelativeTimeStyle.ago);

/// The same calendar buckets as [compactRelativeTimeAgo], without abbreviations.
String spokenRelativeTimeAgo({
  required DateTime when,
  required DateTime now,
  required L10n l10n,
}) => _relativeTimeAgo(when, now, l10n, RelativeTimeStyle.spoken);

String _relativeTimeAgo(
  DateTime when,
  DateTime now,
  L10n l10n,
  RelativeTimeStyle style,
) => _formatRelativeAge(
  now.difference(when),
  l10n,
  style,
  days: () => _calendarDaysBetween(when.toLocal(), now),
);

/// Full spoken card age in place of visual abbreviations. Past a week it is
/// the same date the eye reads.
String cardRelativeAgeSpoken({
  required DateTime when,
  required DateTime now,
  required L10n l10n,
}) => relativeOrDate(
  when: when,
  now: now,
  l10n: l10n,
  style: RelativeTimeStyle.spoken,
);

int _calendarDaysBetween(DateTime localWhen, DateTime now) => DateTime(
  now.year,
  now.month,
  now.day,
).difference(DateTime(localWhen.year, localWhen.month, localWhen.day)).inDays;

enum _AgeUnit { now, minutes, hours, days }

_AgeUnit _bucket(Duration elapsed) {
  if (elapsed.inMinutes < 1) return _AgeUnit.now;
  if (elapsed.inHours < 1) return _AgeUnit.minutes;
  if (elapsed.inDays < 1) return _AgeUnit.hours;
  return _AgeUnit.days;
}

String _formatRelativeAge(
  Duration elapsed,
  L10n l10n,
  RelativeTimeStyle style, {
  required int Function() days,
}) => switch ((style, _bucket(elapsed))) {
  (RelativeTimeStyle.compact, _AgeUnit.now) => l10n.relativeTimeCompactNow,
  (RelativeTimeStyle.compact, _AgeUnit.minutes) =>
    l10n.relativeTimeCompactMinutes(elapsed.inMinutes),
  (RelativeTimeStyle.compact, _AgeUnit.hours) => l10n.relativeTimeCompactHours(
    elapsed.inHours,
  ),
  (RelativeTimeStyle.compact, _AgeUnit.days) => l10n.relativeTimeCompactDays(
    days(),
  ),
  (RelativeTimeStyle.spoken, _AgeUnit.now) => l10n.relativeTimeSpokenNow,
  (RelativeTimeStyle.spoken, _AgeUnit.minutes) =>
    l10n.relativeTimeSpokenMinutes(elapsed.inMinutes),
  (RelativeTimeStyle.spoken, _AgeUnit.hours) => l10n.relativeTimeSpokenHours(
    elapsed.inHours,
  ),
  (RelativeTimeStyle.spoken, _AgeUnit.days) => l10n.relativeTimeSpokenDays(
    days(),
  ),
  (RelativeTimeStyle.ago, _AgeUnit.now) => l10n.relativeTimeJustNow,
  (RelativeTimeStyle.ago, _AgeUnit.minutes) => l10n.relativeTimeMinutesAgo(
    elapsed.inMinutes,
  ),
  (RelativeTimeStyle.ago, _AgeUnit.hours) => l10n.relativeTimeHoursAgo(
    elapsed.inHours,
  ),
  (RelativeTimeStyle.ago, _AgeUnit.days) => l10n.relativeTimeDaysAgo(days()),
  (RelativeTimeStyle.presence, _AgeUnit.now) =>
    l10n.chatPresenceLastSeenJustNow,
  (RelativeTimeStyle.presence, _AgeUnit.minutes) =>
    l10n.chatPresenceLastSeenMinutes(elapsed.inMinutes),
  (RelativeTimeStyle.presence, _AgeUnit.hours) =>
    l10n.chatPresenceLastSeenHours(elapsed.inHours),
  (RelativeTimeStyle.presence, _AgeUnit.days) => l10n.chatPresenceLastSeenDays(
    days(),
  ),
};
