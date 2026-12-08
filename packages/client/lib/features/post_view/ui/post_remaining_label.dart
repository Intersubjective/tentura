import 'package:flutter/widgets.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';

import 'package:tentura/design_system/components/tentura_lifetime.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// Countdown with unified buckets (#1081): whole days use ceiling only when the
/// remainder is at least 24h (so composer/detail agree on day boundaries); below
/// that, hours use truncated wall time ([Duration.inHours]), minutes use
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
  final hours = remaining.inHours;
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

/// Stable 3 d / 2 d boundary for tests and golden-less regression checks.
@visibleForTesting
int postRemainingCeilDaysForTests(Duration remaining) =>
    _defaultCeilDays(remaining);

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
}) => _lifetimeLabel(_lifetimeAt(l10n, now, expiresAt, archived));

String _lifetimeLabel(PostLifetimeState state) =>
    state.remaining == null ? state.label : '$_hourglass${state.label}';

PostLifetimeState _lifetimeAt(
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
    warn:
        remaining > Duration.zero && remaining < BeaconPostLifetime.warnBefore,
  );
}

/// Rebuilds while visible so an open Post's lifetime keeps counting down.
class PostLifetimeTicker extends StatelessWidget {
  const PostLifetimeTicker({
    required this.expiresAt,
    required this.archived,
    required this.builder,
    super.key,
  });

  final DateTime? expiresAt;
  final bool archived;
  final Widget Function(BuildContext context, String label) builder;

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

  @override
  Widget build(BuildContext context) => state(
    expiresAt: expiresAt,
    archived: archived,
    builder: (context, snapshot) => builder(context, _lifetimeLabel(snapshot)),
  );
}
