import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/activity/constellation_activity_live_planner.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_activity.dart';

/// Live Field activity: server answers in, planned impulse starts on the
/// monotonic clock out. Dates are far from any device clock on purpose.

const _viewer = 'viewer';

/// A slot start on the server clock.
final _s = DateTime.utc(2031, 3, 4, 10);

Duration _sec(num seconds) =>
    Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());

typedef _Identity = ({String personId, String beaconId, DateTime slot});

typedef _Start = ({Duration at, _Identity id});

ConstellationActivityEvent _event(String person, String beacon, num slot) =>
    ConstellationActivityEvent(
      personId: person,
      beaconId: beacon,
      slot: _s.add(_sec(slot)),
    );

/// An answer whose server clock is [asOf] seconds after [_s].
ConstellationActivity _answer({
  required num asOf,
  required num sentAt,
  required List<ConstellationActivityEvent> events,
}) => ConstellationActivity(
  asOf: _s.add(_sec(asOf)),
  sentAt: _sec(sentAt),
  events: events,
);

ConstellationActivityLivePlanner _planner() =>
    ConstellationActivityLivePlanner(viewerId: _viewer);

_Identity _id(ConstellationActivityEvent e) =>
    (personId: e.personId, beaconId: e.beaconId, slot: e.slot);

/// The planned starts, earliest first.
List<_Start> _starts(ConstellationActivityLivePlanner planner) => [
  for (final s in planner.starts) (at: s.at, id: _id(s.event)),
]..sort((a, b) => a.at.compareTo(b.at));

/// A generated hour of heavy activity, polled every 40 s. Returns every start
/// that was ever planned.
List<_Start> _busyHour({required bool dropDueStarts}) {
  final random = Random(20310304);
  final history = [
    for (var slot = -60; slot < 3600; slot += 10)
      for (var i = 0; i < 4; i++)
        _event('P${random.nextInt(6)}', 'B${random.nextInt(5)}', slot),
  ];
  final planner = _planner();
  final planned = <_Identity, Duration>{};
  for (var poll = 0; poll * 40 < 3600; poll++) {
    final asOf = poll * 40 + 3;
    final sentAt = 100 + poll * 40;
    final now = _sec(sentAt + random.nextInt(3));
    if (dropDueStarts) planner.dropDueBefore(now);
    final events = [
      for (final e in history.reversed)
        if (!e.slot.isAfter(_s.add(_sec(asOf))) &&
            !e.slot.isBefore(_s.add(_sec(asOf - 60))))
          e,
    ];
    planner.add(
      _answer(asOf: asOf, sentAt: sentAt, events: events),
      now: now,
    );
    for (final start in _starts(planner)) {
      final earlier = planned[start.id];
      if (earlier != null) {
        expect(start.at, earlier, reason: 'a planned start moved');
        continue;
      }
      final slotAt = start.id.slot.difference(_s) + _sec(100 - 3);
      expect(start.at, greaterThanOrEqualTo(now), reason: 'in the past');
      expect(
        start.at,
        lessThanOrEqualTo(slotAt + _sec(60)),
        reason: 'later than slot + 60 s',
      );
      planned[start.id] = start.at;
    }
  }
  return [
    for (final entry in planned.entries) (at: entry.value, id: entry.key),
  ]..sort((a, b) => a.at.compareTo(b.at));
}

void _expectLivePacing(List<_Start> starts) {
  expect(starts.length, greaterThan(60), reason: 'a busy hour was not shown');
  for (var i = 0; i < starts.length; i++) {
    final start = starts[i];
    if (i >= 6) {
      expect(
        start.at - starts[i - 6].at,
        greaterThanOrEqualTo(_sec(60)),
        reason: 'more than 6 starts in 60 s',
      );
    }
    final earlier = starts.sublist(0, i);
    expect(
      earlier.where((e) => start.at - e.at < _sec(2.1)).length,
      lessThan(2),
      reason: 'more than 2 impulses at once',
    );
    for (final e in earlier) {
      final gap = start.at - e.at;
      expect(gap, greaterThanOrEqualTo(_sec(2.5)), reason: 'any two starts');
      if (e.id.beaconId == start.id.beaconId) {
        expect(gap, greaterThanOrEqualTo(_sec(6)), reason: 'one object');
        if (e.id.personId == start.id.personId) {
          expect(gap, greaterThanOrEqualTo(_sec(60)), reason: 'one pair');
        }
      }
    }
  }
}

void main() {
  group('when an impulse starts', () {
    // Server time is slot + 20 s when the request is sent at elapsed 100 s,
    // so slot + 50 s is elapsed 130 s.
    ConstellationActivity answer(List<ConstellationActivityEvent> events) =>
        _answer(asOf: 20, sentAt: 100, events: events);

    Duration alone(ConstellationActivityEvent event) {
      final planner = _planner()..add(answer([event]), now: _sec(101));
      return _starts(planner).single.at;
    }

    test('it is slot + 50 s plus up to 5 s, the same every time', () {
      final event = _event('A', 'X', 0);

      final at = alone(event);

      expect(at, greaterThanOrEqualTo(_sec(130)));
      expect(at, lessThanOrEqualTo(_sec(135)));
      expect(alone(event), at);
    });

    test('the offset depends on who was active on what', () {
      final times = {
        for (var i = 0; i < 20; i++) alone(_event('P$i', 'B$i', 0)),
      };

      expect(times.length, greaterThan(1));
      expect(
        times,
        everyElement(
          allOf(
            greaterThanOrEqualTo(_sec(130)),
            lessThanOrEqualTo(_sec(135)),
          ),
        ),
      );
    });

    test('two events in one slot start at different, repeatable moments', () {
      final events = [_event('A', 'X', 0), _event('B', 'Y', 0)];

      List<_Start> plan() =>
          _starts(_planner()..add(answer(events), now: _sec(101)));

      final first = plan();
      expect(first, hasLength(2));
      expect(first[0].at, isNot(first[1].at));
      expect(plan(), first);
    });

    test('a late answer starts at once, never in the past', () {
      final planner = _planner()
        ..add(
          _answer(asOf: 52, sentAt: 100, events: [_event('A', 'X', 0)]),
          now: _sec(107),
        );

      expect(_starts(planner).single.at, _sec(107));
    });

    test('an answer received after slot + 60 s gives no start', () {
      final planner = _planner()
        ..add(
          _answer(asOf: 52, sentAt: 100, events: [_event('A', 'X', 0)]),
          now: _sec(109),
        );

      expect(planner.starts, isEmpty);
    });

    for (final response in [0, 5, 12]) {
      test('no start is later than slot + 60 s when the answer takes '
          '$response s', () {
        // Server time is slot + 55 s at sending: slot + 60 s is elapsed 105 s.
        final planner = _planner()
          ..add(
            _answer(
              asOf: 55,
              sentAt: 100,
              events: [_event('B', 'Y', 50), _event('A', 'X', 0)],
            ),
            now: _sec(100 + response),
          );
        final starts = _starts(planner);

        final old = starts.where((s) => s.id.personId == 'A').toList();
        if (response <= 5) {
          expect(old, hasLength(1));
          expect(old.single.at, lessThanOrEqualTo(_sec(105)));
        } else {
          expect(old, isEmpty);
        }
        final young = starts.singleWhere((s) => s.id.personId == 'B');
        expect(young.at, greaterThanOrEqualTo(_sec(100 + response)));
        expect(young.at, lessThanOrEqualTo(_sec(100 + 55)));
      });
    }

    test('events that pacing cannot fit before slot + 60 s are dropped', () {
      final planner = _planner()
        ..add(
          answer([for (var i = 0; i < 10; i++) _event('P$i', 'B$i', 0)]),
          now: _sec(101),
        );
      final starts = _starts(planner);

      // Server time is slot + 20 s at elapsed 100 s, so these can start from
      // elapsed 130 s (slot + 50 s) to 140 s (slot + 60 s). At 2.5 s apart
      // five fit at most.
      expect(starts.length, inInclusiveRange(1, 5));
      expect(
        starts.map((s) => s.at),
        everyElement(lessThanOrEqualTo(_sec(140))),
      );
      for (var i = 1; i < starts.length; i++) {
        expect(
          starts[i].at - starts[i - 1].at,
          greaterThanOrEqualTo(_sec(2.5)),
        );
      }
    });
  });

  group('across polls', () {
    test('an identity in two overlapping polls is planned once', () {
      final event = _event('A', 'X', 10);
      final planner = _planner()
        ..add(
          _answer(asOf: 20, sentAt: 100, events: [event]),
          now: _sec(101),
        );
      final first = _starts(planner);
      expect(first, hasLength(1));

      planner.add(
        _answer(asOf: 60, sentAt: 140, events: [_event('A', 'X', 10)]),
        now: _sec(141),
      );

      expect(_starts(planner), first);
    });

    test('an identity that pacing left out is not planned by a later poll', () {
      final events = [for (var i = 0; i < 10; i++) _event('P$i', 'B$i', 0)];
      final planner = _planner()
        ..add(
          _answer(asOf: 20, sentAt: 100, events: events),
          now: _sec(101),
        );
      final first = _starts(planner);
      expect(first.length, inInclusiveRange(1, 5));

      // This answer puts server time 8 s earlier than the first one did (the
      // first request was slower), so slot + 60 s is now elapsed 148 s and
      // there is room for more starts. The events were already seen.
      planner.add(
        _answer(asOf: 42, sentAt: 130, events: events),
        now: _sec(131),
      );

      expect(_starts(planner), first);
    });

    test('a later poll moves no start that is already planned', () {
      final planner = _planner()
        ..add(
          _answer(asOf: 20, sentAt: 100, events: [_event('A', 'X', 10)]),
          now: _sec(101),
        );
      final first = _starts(planner).single;

      planner.add(
        _answer(
          asOf: 60,
          sentAt: 140,
          events: [_event('B', 'Y', 50), _event('A', 'X', 10)],
        ),
        now: _sec(141),
      );

      final starts = _starts(planner);
      expect(starts, hasLength(2));
      expect(starts, contains(first));
    });

    test('the pair limit holds against starts of an earlier poll', () {
      final planner = _planner()
        ..add(
          _answer(asOf: 20, sentAt: 100, events: [_event('A', 'X', 0)]),
          now: _sec(101),
        );
      final first = _starts(planner).single;

      planner.add(
        _answer(
          asOf: 60,
          sentAt: 140,
          events: [
            _event('B', 'Y', 30),
            _event('A', 'X', 30),
            _event('A', 'X', 0),
          ],
        ),
        now: _sec(141),
      );

      final added = _starts(planner).where((s) => s != first).toList();
      expect(added.map((s) => s.id), [_id(_event('B', 'Y', 30))]);
    });

    test('a start dropped as due is not planned again', () {
      final event = _event('A', 'X', 0);
      final planner = _planner()
        ..add(
          _answer(asOf: 20, sentAt: 100, events: [event]),
          now: _sec(101),
        );
      final at = _starts(planner).single.at;

      planner.dropDueBefore(at + _sec(1));
      expect(planner.starts, isEmpty);
      planner.add(
        _answer(asOf: 56, sentAt: 136, events: [event]),
        now: _sec(137),
      );

      expect(planner.starts, isEmpty);
    });
  });

  group('limits', () {
    test('hold over a busy hour polled every 40 s', () {
      _expectLivePacing(_busyHour(dropDueStarts: false));
    });

    test('hold when due starts are taken away before each poll', () {
      _expectLivePacing(_busyHour(dropDueStarts: true));
    });

    test('one pair in 50 slots within a minute gives one start', () {
      final planner = _planner()
        ..add(
          _answer(
            asOf: 50,
            sentAt: 100,
            events: [for (var i = 49; i >= 0; i--) _event('A', 'X', i)],
          ),
          now: _sec(101),
        );

      expect(planner.starts, hasLength(1));
    });
  });

  test("the viewer's own events cause no start", () {
    final planner = _planner()
      ..add(
        _answer(
          asOf: 25,
          sentAt: 100,
          events: [
            _event('B', 'Y', 20),
            _event(_viewer, 'X', 10),
            _event('A', 'X', 0),
          ],
        ),
        now: _sec(101),
      );

    expect(_starts(planner).map((s) => s.id.personId), ['A', 'B']);
  });

  group('removing planned starts', () {
    ConstellationActivityLivePlanner planned() => _planner()
      ..add(
        _answer(
          asOf: 25,
          sentAt: 100,
          events: [
            _event('B', 'X', 20),
            _event('A', 'Y', 10),
            _event('A', 'X', 0),
          ],
        ),
        now: _sec(101),
      );

    test('dropDueBefore removes earlier starts and keeps the others', () {
      final planner = planned();
      final before = _starts(planner);
      expect(before, hasLength(3));

      planner.dropDueBefore(before[1].at);

      expect(_starts(planner), before.sublist(1));
    });

    test('removePairs removes only the given pairs', () {
      final planner = planned();
      expect(planner.starts, hasLength(3));

      planner.removePairs({(personId: 'A', beaconId: 'X')});

      expect(
        _starts(planner).map((s) => (s.id.personId, s.id.beaconId)),
        unorderedEquals([('A', 'Y'), ('B', 'X')]),
      );
    });
  });

  test('after 24 h of polls only identities of the last two minutes are '
      'held', () {
    final planner = _planner();
    final planned = <_Identity>{};
    for (var poll = 0; poll < 24 * 90; poll++) {
      final asOf = poll * 40;
      final now = _sec(101 + asOf);
      planner
        ..dropDueBefore(now)
        ..add(
          _answer(
            asOf: asOf,
            sentAt: 100 + asOf,
            events: [
              for (var age = 0; age <= 50; age += 10)
                _event('P$age', 'B${poll % 7}', asOf - age),
            ],
          ),
          now: now,
        );

      // "The last two minutes" is measured by slot time on the server clock.
      final serverNow = _s.add(_sec(asOf + 1));
      final oldest = serverNow.subtract(_sec(120));
      expect(
        planner.seenIdentities.where((i) => i.slot.isBefore(oldest)),
        isEmpty,
        reason: 'poll $poll',
      );
      // A later answer can still repeat a slot that began under 60 s ago.
      planned.addAll(_starts(planner).map((s) => s.id));
      final repeatable = planned.where(
        (i) => !i.slot.isBefore(serverNow.subtract(_sec(60))),
      );
      final seen = {
        for (final i in planner.seenIdentities)
          (personId: i.personId, beaconId: i.beaconId, slot: i.slot),
      };
      expect(
        seen.containsAll(repeatable),
        isTrue,
        reason: 'a recent identity was forgotten in poll $poll',
      );
    }

    expect(planned.length, greaterThan(24 * 60), reason: 'one a minute');

    expect(planner.seenIdentities, isNotEmpty);
  });
}
