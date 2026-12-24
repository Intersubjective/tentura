import 'package:flutter/widgets.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/enums.dart';

import 'date_format.dart';
import 'relative_time.dart';

/// One-line last-seen / online from snapshot [UserPresenceStatus] + [lastSeenAt]
/// (e.g. Hasura). Uses chat-relative strings under 7 local calendar days, else a
/// localized date.
String profilePresenceDisplayLine({
  required L10n l10n,
  required Locale locale,
  UserPresenceStatus? status,
  DateTime? lastSeenAt,
  DateTime? now,
}) {
  if (status == UserPresenceStatus.online) {
    return l10n.chatPresenceOnline;
  }
  final ts = lastSeenAt;
  if (ts == null || ts.millisecondsSinceEpoch <= 0) {
    return '';
  }
  return relativeOrDate(
    when: ts,
    now: now ?? DateTime.now(),
    l10n: l10n,
    style: RelativeTimeStyle.presence,
    dayBasis: RelativeDayBasis.calendar,
    dateShape: (local) => l10n.profilePresenceLastSeenOnDate(
      formatDateWithYear(local, locale: locale.toString()),
    ),
  );
}
