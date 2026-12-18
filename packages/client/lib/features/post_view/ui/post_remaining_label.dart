import 'package:flutter/widgets.dart';

import 'package:tentura/design_system/components/tentura_lifetime.dart';
import 'package:tentura/design_system/tentura_tone.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// Author «post expiring soon» notification threshold (plan D5); UI warn matches.
const kPostLifetimeWarnThreshold = Duration(hours: 3);

/// Shared lifetime label + warn flag for Field plates, list rows, and detail (#1449).
@immutable
class PostLifetimePlateMetadata {
  const PostLifetimePlateMetadata({
    required this.label,
    required this.warn,
  });

  const PostLifetimePlateMetadata.empty() : label = '', warn = false;

  final String label;
  final bool warn;

  bool get isEmpty => label.isEmpty;

  TenturaTone get tone => warn ? TenturaTone.warn : TenturaTone.neutral;
}

bool postLifetimeShowsWarn(Duration remaining) =>
    remaining > Duration.zero && remaining < kPostLifetimeWarnThreshold;

/// Countdown with unified buckets (#1081, #1448): whole days use ceiling only when the
/// remainder is at least 24h (so composer/detail agree on day boundaries); below
/// that, hours use ceiling for fractional wall time (5 h 59 min → 6 h) except the
/// hour before the day bucket (23 h 59 min stays 23 h); minutes use
/// [Duration.inMinutes] (at least one minute when time is left).
/// Feed warnings round to the nearest hour, with half hours rounded down to
/// avoid overstating the remaining time on the card.
String postRemainingLabel(
  L10n l10n,
  Duration remaining, {
  int Function(Duration d)? ceilDays,
  bool spoken = false,
  bool forFeed = false,
}) {
  final minutesLabel = spoken
      ? l10n.postRemainingSpokenMinutes
      : l10n.postRemainingMinutes;
  if (remaining.inMicroseconds <= 0) {
    return minutesLabel(1);
  }
  const day = Duration(days: 1);
  if (remaining >= day) {
    final days = (ceilDays ?? _defaultCeilDays)(remaining);
    return spoken
        ? l10n.postRemainingSpokenDays(days)
        : l10n.postRemainingDays(days);
  }
  final hours = _displayHours(
    remaining,
    roundToNearest: forFeed && postLifetimeShowsWarn(remaining),
  );
  if (hours >= 1) {
    return spoken
        ? l10n.postRemainingSpokenHours(hours)
        : l10n.postRemainingHours(hours);
  }
  return minutesLabel(
    remaining.inMinutes < 1 ? 1 : remaining.inMinutes,
  );
}

int _defaultCeilDays(Duration d) {
  if (d.inMicroseconds <= 0) return 0;
  return (d.inMicroseconds + Duration.microsecondsPerDay - 1) ~/
      Duration.microsecondsPerDay;
}

int _displayHours(Duration remaining, {bool roundToNearest = false}) {
  final truncated = remaining.inHours;
  if (truncated < 1) return 0;
  if (remaining <=
      Duration(hours: truncated, minutes: roundToNearest ? 30 : 0)) {
    return truncated;
  }
  final ceiled = truncated + 1;
  return ceiled >= 24 ? truncated : ceiled;
}

/// Stable 3 d / 2 d boundary for tests and golden-less regression checks.
@visibleForTesting
int postRemainingCeilDaysForTests(Duration remaining) =>
    _defaultCeilDays(remaining);

@visibleForTesting
int postRemainingDisplayHoursForTests(Duration remaining) =>
    _displayHours(remaining);

PostLifetimePlateMetadata postLifetimePlateMetadata(
  L10n l10n,
  Duration remaining, {
  bool visible = false,
}) {
  if (remaining.isNegative || remaining == Duration.zero) {
    return const PostLifetimePlateMetadata.empty();
  }
  final label = visible
      ? postRemainingVisibleLabel(l10n, remaining)
      : postRemainingLabel(l10n, remaining);
  return PostLifetimePlateMetadata(
    label: label,
    warn: postLifetimeShowsWarn(remaining),
  );
}

const _hourglass = '⏳ ';

/// Same duration math as [postRemainingLabel], with the hourglass shown on Post surfaces (#248).
String postRemainingVisibleLabel(L10n l10n, Duration remaining) =>
    '$_hourglass${postRemainingLabel(l10n, remaining)}';

/// Lifetime line for a Post deadline at [now] (Field, list rows, map labels).
String postLifetimeLineForDeadline(
  L10n l10n, {
  required DateTime now,
  required DateTime? expiresAt,
  required bool archived,
}) => postLifetimePlateMetadataForDeadline(
  l10n,
  now: now,
  expiresAt: expiresAt,
  archived: archived,
  visible: true,
).label;

PostLifetimePlateMetadata postLifetimePlateMetadataForDeadline(
  L10n l10n, {
  required DateTime now,
  required DateTime? expiresAt,
  required bool archived,
  bool visible = false,
}) {
  final state = _postLifetimeStateAt(
    l10n,
    now,
    expiresAt,
    archived,
    forFeed: false,
  );
  final remaining = state.remaining;
  if (remaining == null) {
    return PostLifetimePlateMetadata(label: state.label, warn: state.warn);
  }
  if (remaining == Duration.zero) {
    return const PostLifetimePlateMetadata.empty();
  }
  return PostLifetimePlateMetadata(
    label: visible ? '$_hourglass${state.label}' : state.label,
    warn: state.warn,
  );
}

PostLifetimeState _postLifetimeStateAt(
  L10n l10n,
  DateTime now,
  DateTime? expiresAt,
  bool archived, {
  bool forFeed = true,
}) {
  final remaining = expiresAt?.difference(now);
  if (archived || (remaining?.isNegative ?? false)) {
    return PostLifetimeState.inactive(label: l10n.postArchivedMarker);
  }
  if (remaining == null) return const PostLifetimeState.inactive(label: '');
  return PostLifetimeState(
    remaining: remaining,
    label: postRemainingLabel(l10n, remaining, forFeed: forFeed),
    warn: postLifetimeShowsWarn(remaining),
  );
}

/// Rebuilds while visible so an open Post's lifetime keeps counting down.
class PostLifetimeTicker extends StatelessWidget {
  PostLifetimeTicker({
    required DateTime? expiresAt,
    required bool archived,
    required Widget Function(BuildContext, PostLifetimePlateMetadata) builder,
    bool visible = true,
    Key? key,
  }) : this._(
         (context, l10n, now) => builder(
           context,
           postLifetimePlateMetadataForDeadline(
             l10n,
             now: now,
             expiresAt: expiresAt,
             archived: archived,
             visible: visible,
           ),
         ),
         key: key,
       );

  /// Builds both lifetime indicators from one snapshot on every shared tick.
  PostLifetimeTicker.state({
    required DateTime? expiresAt,
    required bool archived,
    required Widget Function(BuildContext, PostLifetimeState) builder,
    DateTime Function()? clock,
    Key? key,
  }) : this._(
         (context, l10n, now) => builder(
           context,
           _postLifetimeStateAt(
             l10n,
             clock?.call() ?? now,
             expiresAt,
             archived,
           ),
         ),
         key: key,
       );

  const PostLifetimeTicker._(this._builder, {super.key});

  final Widget Function(BuildContext, L10n, DateTime) _builder;

  @override
  Widget build(BuildContext context) => RelativeTimestampTicker(
    builder: (context) => _builder(
      context,
      L10n.of(context)!,
      RelativeTimestampTicker.now(),
    ),
  );
}
