import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';

/// Pending-invite subtitle: `Invite link created {relative time}`.
String invitePendingSubtitle({
  required L10n l10n,
  required DateTime when,
  required DateTime now,
}) => l10n.invitePendingCreatedAgo(
  spokenRelativeTimeAgo(when: when, now: now, l10n: l10n),
);
