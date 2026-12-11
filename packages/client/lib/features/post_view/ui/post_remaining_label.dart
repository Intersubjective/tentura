import 'package:flutter/widgets.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';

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
String postRemainingLabel(
  L10n l10n,
  Duration remaining, {
  int Function(Duration d)? ceilDays,
}) {
  if (remaining.inMicroseconds <= 0) {
    return l10n.postRemainingMinutes(1);
  }
  const day = Duration(days: 1);
  if (remaining >= day) {
    final days = (ceilDays ?? _defaultCeilDays)(remaining);
    return l10n.postRemainingDays(days);
  }
  final hours = _displayHours(remaining);
  if (hours >= 1) return l10n.postRemainingHours(hours);
  return l10n.postRemainingMinutes(
    remaining.inMinutes < 1 ? 1 : remaining.inMinutes,
  );
}

int _defaultCeilDays(Duration d) {
  if (d.inMicroseconds <= 0) return 0;
  return (d.inMicroseconds + Duration.microsecondsPerDay - 1) ~/
      Duration.microsecondsPerDay;
}

int _displayHours(Duration remaining) {
  final truncated = remaining.inHours;
  if (truncated < 1) return 0;
  if (remaining <= Duration(hours: truncated)) return truncated;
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
  if (archived) {
    return PostLifetimePlateMetadata(
      label: l10n.postArchivedMarker,
      warn: false,
    );
  }
  final end = expiresAt;
  if (end == null) return const PostLifetimePlateMetadata.empty();
  final remaining = end.difference(now);
  if (remaining.isNegative) {
    return PostLifetimePlateMetadata(
      label: l10n.postArchivedMarker,
      warn: false,
    );
  }
  return postLifetimePlateMetadata(l10n, remaining, visible: visible);
}

PostLifetimeState _lifetimeStateAt(
  L10n l10n,
  DateTime now,
  DateTime? expiresAt,
  bool archived,
) {
  final remaining = expiresAt?.difference(now);
  if (archived || (remaining?.isNegative ?? false)) {
    return PostLifetimeState.inactive(label: l10n.postArchivedMarker);
  }
  if (remaining == null) return const PostLifetimeState.inactive(label: '');
  return PostLifetimeState(
    remaining: remaining,
    label: postRemainingLabel(l10n, remaining),
    warn: postLifetimeShowsWarn(remaining),
  );
}

/// Rebuilds while visible so an open Post's lifetime keeps counting down.
class PostLifetimeTicker extends StatelessWidget {
  const PostLifetimeTicker({
    required this.expiresAt,
    required this.archived,
    required this.builder,
    this.visible = true,
    super.key,
  });

  final DateTime? expiresAt;
  final bool archived;

  /// When true (default), the label includes the hourglass prefix (#248).
  final bool visible;

  final Widget Function(
    BuildContext context,
    PostLifetimePlateMetadata metadata,
  )
  builder;

  /// Builds both lifetime indicators from one snapshot on every tick.
  static Widget state({
    required DateTime? expiresAt,
    required bool archived,
    required Widget Function(BuildContext, PostLifetimeState) builder,
    Key? key,
  }) => RelativeTimestampTicker(
    key: key,
    builder: (context) => builder(
      context,
      _lifetimeAt(
        L10n.of(context)!,
        RelativeTimestampTicker.now(),
        expiresAt,
        archived,
      ),
    ),
  );

  /// Builds both lifetime indicators ([TenturaLifetimePill] and
  /// [TenturaLifetimeBar]) from one snapshot on every tick.
  static Widget state({
    required DateTime? expiresAt,
    required bool archived,
    required Widget Function(BuildContext, PostLifetimeState) builder,
    Key? key,
  }) => RelativeTimestampTicker(
    key: key,
    builder: (context) => builder(
      context,
      _lifetimeStateAt(
        L10n.of(context)!,
        RelativeTimestampTicker.now(),
        expiresAt,
        archived,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return RelativeTimestampTicker(
      builder: (context) {
        final l10n = L10n.of(context)!;
        final now = RelativeTimestampTicker.now();
        final metadata = postLifetimePlateMetadataForDeadline(
          l10n,
          now: now,
          expiresAt: expiresAt,
          archived: archived,
          visible: visible,
        );
        return builder(context, metadata);
      },
    );
  }
}
