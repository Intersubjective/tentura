import 'package:clock/clock.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/calendar_day_display.dart';

/// Calendar-relative deadline copy: overdue / due today / due tomorrow / short weekday.
///
/// Same semantics as the My Work status strip time slot when the beacon has a deadline.
/// When [startAt] is set, a past [endAt] is treated as an ended event (not overdue).
({String text, bool overdue})? beaconCardCalendarDeadlineStatus(
  L10n l10n,
  DateTime? endAt, {
  DateTime? startAt,
  DateTime? now,
  DateTime? deadlineDate,
}) {
  if (endAt == null) return null;
  final nowLocal = (now ?? clock.now()).toLocal();
  final pickedDay = startAt == null ? deadlineDate : null;
  final cutoff = viewerDeadlineCutoff(endAt, deadlineDate: pickedDay);
  if (!nowLocal.isBefore(cutoff)) {
    if (startAt != null) {
      return (text: l10n.inboxDeadlineEnded, overdue: false);
    }
    return (text: l10n.myWorkStatusOverdue, overdue: true);
  }
  final day = pickedDay ?? endAt.toLocal();
  final endDay = DateTime(day.year, day.month, day.day);
  final todayDay = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final daysAhead = calendarDaysBetween(todayDay, endDay);
  if (daysAhead == 0) {
    return (text: l10n.myWorkStatusDueToday, overdue: false);
  }
  if (daysAhead == 1) {
    return (text: l10n.myWorkStatusDueTomorrow, overdue: false);
  }
  final label = formatFutureCalendarDayLabel(l10n, endDay, todayDay);
  if (daysAhead < 7) {
    return (text: l10n.myWorkStatusDueWeekday(label), overdue: false);
  }
  return (text: label, overdue: false);
}

/// Remaining time line for inbox / My Work beacon cards (deadline [endAt]).
///
/// Uses hours-only below 24h; from 24h upward shows days and hours (e.g. `2d 5h left`).
({String text, bool urgent})? beaconCardDeadlineRemainingMeta(
  L10n l10n,
  DateTime? endAt,
) {
  if (endAt == null) return null;
  final now = DateTime.now();
  if (!endAt.isAfter(now)) {
    return (text: l10n.inboxDeadlineEnded, urgent: true);
  }
  final d = endAt.difference(now);
  final totalHours = d.inHours;
  if (totalHours < 1) {
    return (text: l10n.inboxDeadlineLessThanHour, urgent: true);
  }
  if (totalHours >= 24) {
    final days = d.inDays;
    final hoursInDay = totalHours % 24;
    return (
      text: l10n.inboxDeadlineDaysHoursRemaining(days, hoursInDay),
      urgent: false,
    );
  }
  final urgent = totalHours < 24;
  return (text: l10n.inboxDeadlineHoursRemaining(totalHours), urgent: urgent);
}

/// Ultra-compact remaining time for inbox deadline pill (e.g. `31d`, `4h`).
///
/// The `urgent` flag is true when under 24h or already ended.
({String text, bool urgent})? compactDeadlineLabel(L10n l10n, DateTime? endAt) {
  if (endAt == null) return null;
  final now = DateTime.now();
  if (!endAt.isAfter(now)) {
    return (text: l10n.inboxDeadlineEnded, urgent: true);
  }
  final d = endAt.difference(now);
  final totalHours = d.inHours;
  if (totalHours < 1) {
    return (text: l10n.inboxDeadlinePillUnderHour, urgent: true);
  }
  if (totalHours < 24) {
    return (text: l10n.inboxDeadlinePillHours(totalHours), urgent: true);
  }
  final days = d.inDays;
  return (text: l10n.inboxDeadlinePillDays(days), urgent: false);
}
