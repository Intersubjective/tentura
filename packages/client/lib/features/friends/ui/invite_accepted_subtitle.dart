import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';

/// Accepted-invite subtitle: relative under 7 days ("Joined 3h ago"),
/// absolute date at/after ("Joined on Aug 14") so it never decays into a
/// meaningless "Joined 47d ago".
String inviteAcceptedSubtitle({
  required L10n l10n,
  required DateTime acceptedAt,
  required DateTime now,
}) => relativeOrDate(
  when: acceptedAt,
  now: now,
  l10n: l10n,
  style: RelativeTimeStyle.ago,
  dayBasis: RelativeDayBasis.calendarWithElapsedCutoff,
  relativeLabel: l10n.friendsInviteJoinedRelative,
  dateShape: (local) => l10n.friendsInviteJoinedOn(
    formatScheduleDate(local, localeName: l10n.localeName, now: now),
  ),
);
