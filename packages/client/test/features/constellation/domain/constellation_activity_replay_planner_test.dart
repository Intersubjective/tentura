import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/activity/constellation_activity_replay_planner.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_activity.dart';

/// The replay of the last 24 h of Field activity: one answer placed on 25 s,
/// with a clock that tells the server time at every replay position.

const _planner = ConstellationActivityReplayPlanner();

const _length = Duration(seconds: 25);
const _impulse = Duration(milliseconds: 2100);

/// Tolerance for rounding: 1 us of replay position is about 3.5 ms of server time.
const _rounding = Duration(milliseconds: 10);

final _asOf = DateTime.utc(2031, 3, 4, 10, 7);

typedef _Identity = ({String personId, String beaconId, DateTime slot});

typedef _Start = ({Duration at, _Identity id});

ConstellationActivityEvent _event(
  String person,
  String beacon,
  DateTime slot,
) => ConstellationActivityEvent(
  personId: person,
  beaconId: beacon,
  slot: slot,
);

/// An answer as the server gives it: newest events first.
ConstellationActivity _answer(
  List<ConstellationActivityEvent> events, {
  DateTime? asOf,
}) => ConstellationActivity(
  asOf: asOf ?? _asOf,
  sentAt: const Duration(seconds: 100),
  events: [...events]..sort((a, b) => b.slot.compareTo(a.slot)),
);

/// The 15 min slot that contains [time].
DateTime _slotOf(DateTime time) => DateTime.utc(
  time.year,
  time.month,
  time.day,
  time.hour,
  time.minute - time.minute % 15,
);

ConstellationActivity _generatedDay(int seed) {
  final random = Random(seed);
  final first = _slotOf(_asOf.subtract(const Duration(hours: 24)));
  return _answer([
    for (var i = 0; i < 600; i++)
      _event(
        'P${random.nextInt(8)}',
        'B${random.nextInt(6)}',
        first.add(Duration(minutes: 15 * random.nextInt(97))),
      ),
  ]);
}

/// The planned starts, earliest first.
List<_Start> _plan(ConstellationActivity answer) => [
  for (final s in _planner.plan(answer).starts)
    (
      at: s.at,
      id: (
        personId: s.event.personId,
        beaconId: s.event.beaconId,
        slot: s.event.slot,
      ),
    ),
]..sort((a, b) => a.at.compareTo(b.at));

void _expectReplayPacing(List<_Start> starts) {
  expect(starts.length, lessThanOrEqualTo(90));
  for (var i = 0; i < starts.length; i++) {
    final start = starts[i];
    expect(start.at, greaterThanOrEqualTo(Duration.zero));
    expect(start.at + _impulse, lessThanOrEqualTo(_length));
    final earlier = starts.sublist(0, i);
    expect(
      earlier.where((e) => start.at - e.at < _impulse).length,
      lessThan(6),
      reason: 'more than 6 impulses at once',
    );
    for (final e in earlier) {
      final gap = start.at - e.at;
      expect(
        gap,
        greaterThanOrEqualTo(const Duration(milliseconds: 200)),
        reason: 'any two starts',
      );
      if (e.id.beaconId == start.id.beaconId) {
        expect(
          gap,
          greaterThanOrEqualTo(const Duration(milliseconds: 500)),
          reason: 'one object',
        );
        if (e.id.personId == start.id.personId) {
          expect(
            gap,
            greaterThanOrEqualTo(const Duration(milliseconds: 2200)),
            reason: 'one pair',
          );
        }
      }
    }
  }
}

/// Server time every 100 ms of the replay.
List<DateTime> _clock(ConstellationActivity answer) {
  final plan = _planner.plan(answer);
  return [
    for (var ms = 0; ms <= 25000; ms += 100)
      plan.serverTimeAt(Duration(milliseconds: ms)),
  ];
}

Matcher _near(DateTime expected) => predicate<DateTime>(
  (t) => t.isUtc && t.difference(expected).abs() <= _rounding,
  'UTC, at $expected',
);

void main() {
  group('pacing', () {
    for (final seed in [1, 20310304, 77]) {
      test('a generated day fits the limits (seed $seed)', () {
        final starts = _plan(_generatedDay(seed));

        expect(starts, isNotEmpty);
        _expectReplayPacing(starts);
      });
    }

    test('200 events in one slot fit the limits', () {
      final starts = _plan(
        _answer([
          for (var i = 0; i < 200; i++)
            _event('P$i', 'B$i', DateTime.utc(2031, 3, 4, 3)),
        ]),
      );

      expect(starts, isNotEmpty);
      _expectReplayPacing(starts);
    });
  });

  group('replay clock', () {
    test('runs from 24 h before the answer to the answer, never back', () {
      final samples = _clock(_generatedDay(1));

      expect(samples.first, _near(DateTime.utc(2031, 3, 3, 10, 7)));
      expect(samples.last, _near(_asOf));
      for (var i = 1; i < samples.length; i++) {
        expect(samples[i].isBefore(samples[i - 1]), isFalse, reason: '$i');
      }
    });

    test('gives the right UTC date and time across midnight', () {
      final asOf = DateTime.utc(2031, 1, 1, 3);
      final samples = _clock(
        _answer(
          [_event('A', 'X', DateTime.utc(2030, 12, 31, 23, 45))],
          asOf: asOf,
        ),
      );

      expect(samples.first, _near(DateTime.utc(2030, 12, 31, 3)));
      expect(samples.last, _near(asOf));
      expect(samples.map((t) => t.isUtc), everyElement(isTrue));
    });

    test('follows the order of events more than clock time, so a quiet '
        'stretch is short', () {
      final asOf = DateTime.utc(2031, 3, 4, 10);
      final from = DateTime.utc(2031, 3, 3, 10);
      // 50 events in each 2 h end; with 15 min slots they share eight slots.
      final plan = _planner.plan(
        _answer([
          for (var i = 0; i < 50; i++) ...[
            _event('P$i', 'B$i', from.add(Duration(minutes: 15 * (i % 8)))),
            _event(
              'Q$i',
              'C$i',
              from.add(Duration(hours: 22, minutes: 15 * (i % 8))),
            ),
          ],
        ], asOf: asOf),
      );
      Duration reaches(int hours) {
        final time = from.add(Duration(hours: hours));
        var position = Duration.zero;
        while (position < _length &&
            plan.serverTimeAt(position).isBefore(time)) {
          position += const Duration(milliseconds: 10);
        }
        return position;
      }

      expect(
        (reaches(21) - reaches(3)).inMilliseconds,
        inInclusiveRange(5500, 8000),
      );
    });

    test('shows the time of an event while its impulse starts', () {
      final from = DateTime.utc(2031, 3, 3, 10);
      final events = [
        for (var i = 1; i <= 7; i++)
          _event('P$i', 'B$i', from.add(Duration(hours: 3 * i))),
      ];
      final answer = _answer(events, asOf: DateTime.utc(2031, 3, 4, 10));
      final plan = _planner.plan(answer);
      final starts = _plan(answer);

      expect(
        starts.map((s) => s.id.personId),
        events.map((e) => e.personId),
      );
      // The last one may be moved earlier so that it ends in time.
      for (final start in starts.take(6)) {
        final shown = plan.serverTimeAt(start.at);
        expect(
          shown.isBefore(start.id.slot.subtract(_rounding)),
          isFalse,
          reason: '$shown is before the slot ${start.id.slot}',
        );
        expect(
          shown.isAfter(
            start.id.slot.add(const Duration(minutes: 15)).add(_rounding),
          ),
          isFalse,
          reason: '$shown is after the slot ${start.id.slot}',
        );
      }
    });
  });

  group('what is played', () {
    test("includes the viewer's own events", () {
      final starts = _plan(
        _answer([
          _event('viewer', 'X', DateTime.utc(2031, 3, 3, 20)),
          _event('A', 'Y', DateTime.utc(2031, 3, 4, 2)),
        ]),
      );

      expect(starts.map((s) => s.id.personId), ['viewer', 'A']);
    });

    test('nothing for an empty answer', () {
      expect(_planner.plan(_answer([])).starts, isEmpty);
    });

    final edges = {
      'oldest': DateTime.utc(2031, 3, 3, 10),
      'newest': DateTime.utc(2031, 3, 4, 10),
    };
    for (final MapEntry(key: name, value: slot) in edges.entries) {
      test('a lone event in the $name slot of the window plays in time', () {
        final starts = _plan(_answer([_event('A', 'X', slot)]));

        expect(starts, hasLength(1));
        expect(starts.single.at, greaterThanOrEqualTo(Duration.zero));
        expect(starts.single.at, lessThanOrEqualTo(_length - _impulse));
      });
    }

    test('the same answer gives the same plan and clock', () {
      final first = _plan(_generatedDay(5));

      expect(first, isNotEmpty);
      expect(_plan(_generatedDay(5)), first);
      expect(_clock(_generatedDay(5)), _clock(_generatedDay(5)));
    });
  });
}
