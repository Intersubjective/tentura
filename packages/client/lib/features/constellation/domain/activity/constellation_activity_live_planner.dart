import 'dart:collection';

import 'package:meta/meta.dart';

import '../entity/constellation_activity.dart';
import 'constellation_activity_pacing.dart';

/// Turns the answers of live polls into impulse starts on the elapsed clock.
/// It remembers what it has seen and planned, so that a later answer can
/// neither repeat an event nor break a limit.
final class ConstellationActivityLivePlanner {
  ConstellationActivityLivePlanner({required this.viewerId});

  /// The viewer's own events cause no impulse.
  final String viewerId;

  /// An impulse starts this long after its slot began, plus its own offset.
  static const _delay = Duration(seconds: 50);
  static const _offsetRange = Duration(seconds: 5);

  /// After this long since its slot began an event is no longer played.
  static const _latest = Duration(seconds: 60);

  /// Starts older than this bear on no limit.
  static const _startMemory = Duration(minutes: 1);
  static const _identityMemory = Duration(minutes: 2);

  /// Every start that still counts for the limits, taken away or not.
  final _history = <ConstellationActivityStart>[];
  final _starts = <ConstellationActivityStart>[];
  final _seen = <ConstellationActivityIdentity>{};

  /// Planned starts that have not been taken away, earliest first.
  List<ConstellationActivityStart> get starts => List.unmodifiable(_starts);

  /// Hands off pending starts once, keeping the pacing and identity history.
  List<ConstellationActivityStart> takeStarts() {
    final pending = starts;
    _starts.clear();
    return pending;
  }

  @visibleForTesting
  Set<ConstellationActivityIdentity> get seenIdentities =>
      UnmodifiableSetView(_seen);

  /// Plans what is new in [activity], which arrived at the elapsed clock
  /// reading [now]. On return, compare [dueFrom] with the event's own
  /// deadline, before latency or pacing can move its start forward.
  void add(
    ConstellationActivity activity, {
    required Duration now,
    Duration? dueFrom,
    Set<ConstellationActivityPair>? allowedPairs,
  }) {
    final forgotten = now - _startMemory;
    _history.removeWhere((start) => start.at <= forgotten);
    dropDueBefore(forgotten);

    final fresh =
        <({Duration due, Duration until, ConstellationActivityEvent event})>[];
    for (final event in activity.events) {
      if (event.personId == viewerId) continue;
      if (allowedPairs != null &&
          !allowedPairs.contains((
            personId: event.personId,
            beaconId: event.beaconId,
          ))) {
        continue;
      }
      final identity = (
        personId: event.personId,
        beaconId: event.beaconId,
        slot: event.slot,
      );
      if (!_seen.add(identity)) continue;
      final slotAt = activity.sentAt + event.slot.difference(activity.asOf);
      final due = slotAt + _delay + _offset(identity);
      if (dueFrom != null && due < dueFrom) continue;
      fresh.add((
        due: due,
        until: slotAt + _latest,
        event: event,
      ));
    }
    fresh.sort((a, b) => a.due.compareTo(b.due));

    for (final (:due, :until, :event) in fresh) {
      final at = ConstellationActivityPacing.live.firstStart(
        event,
        _history,
        from: due > now ? due : now,
        until: until,
      );
      if (at == null) continue;
      _history.add((at: at, event: event));
      _starts.add((at: at, event: event));
    }
    _starts.sort((a, b) => a.at.compareTo(b.at));

    final oldest = activity.serverTimeAt(now).subtract(_identityMemory);
    _seen.removeWhere((identity) => identity.slot.isBefore(oldest));
  }

  /// Takes away the starts due before [elapsed]. They are not planned again.
  void dropDueBefore(Duration elapsed) =>
      _starts.removeWhere((start) => start.at < elapsed);

  /// Takes away the starts of [pairs].
  void removePairs(Set<ConstellationActivityPair> pairs) => _starts.removeWhere(
    (start) => pairs.contains((
      personId: start.event.personId,
      beaconId: start.event.beaconId,
    )),
  );

  /// The same for an identity on every run and platform.
  static Duration _offset(ConstellationActivityIdentity identity) {
    final key =
        '${identity.personId}/${identity.beaconId}/'
        '${identity.slot.millisecondsSinceEpoch}';
    var hash = 0;
    for (final unit in key.codeUnits) {
      hash = (hash * 31 + unit) & 0x3fffffff;
    }
    return Duration(milliseconds: hash % (_offsetRange.inMilliseconds + 1));
  }
}
