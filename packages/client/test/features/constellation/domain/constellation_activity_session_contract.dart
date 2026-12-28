import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/constellation/data/repository/constellation_activity_repository.dart';
import 'package:tentura/features/constellation/domain/activity/constellation_activity_pacing.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_activity.dart';
import 'package:tentura/features/constellation/domain/port/constellation_activity_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_activity_case.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_geometry.dart';
import 'package:tentura/features/constellation/ui/util/constellation_activity_timeline.dart';

import '../../../data/service/remote_api_client/retry_later_wire_support.dart';
import '../../../support/constellation_activity_wire_fixture.dart';
import '../../../support/fake_elapsed_clock_port.dart';
import '../../../support/fake_wake_up_port.dart';

const _a = (personId: 'Alice', beaconId: 'X');
const _b = (personId: 'Bob', beaconId: 'Y');
const _c = (personId: 'Clara', beaconId: 'Z');
const _own = (personId: 'viewer', beaconId: 'Z');
const _pairs = {_a, _b, _c, _own};
const _ids = ['X', 'Y', 'Z'];
final _slot = DateTime.utc(2031, 3, 4, 10);

Duration _s(int seconds) => Duration(seconds: seconds);

Matcher _betweenSeconds(int from, int to) =>
    allOf(greaterThanOrEqualTo(_s(from)), lessThanOrEqualTo(_s(to)));

ConstellationActivityEvent _event(
  ConstellationActivityPair pair, [
  int slot = 0,
]) => ConstellationActivityEvent(
  personId: pair.personId,
  beaconId: pair.beaconId,
  slot: _slot.add(_s(slot)),
);

ConstellationActivityPair _pair(ConstellationActivityEvent event) =>
    (personId: event.personId, beaconId: event.beaconId);

enum _Gate {
  accountReady,
  visible,
  tickersEnabled,
  mapMode,
  settingOn,
  noReducedMotion,
}

/// Start the read and complete its future in the same error zone. Forward
/// ordinary assertion failures to the test instead of swallowing them or
/// leaving an errored future trapped on the other side of a zone boundary.
Future<void> _expectNoUncaughtErrors(Future<void> Function() body) async {
  final uncaught = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() {
    unawaited(
      Future<void>.sync(body).then(done.complete, onError: done.completeError),
    );
  }, (error, _) => uncaught.add(error));
  await done.future;
  await pumpEventQueue();
  expect(
    uncaught,
    isEmpty,
    reason: 'live read errors must not escape the session',
  );
}

/// The real timeline asks for a route once per due start, including duplicate
/// starts with the same deadline (which a deadline listener alone would miss).
ConstellationActivityTimeline _timeline(
  List<ConstellationActivityStart> starts,
) {
  final route = constellationActivityRoute(
    source: const ConstellationActivityCircle(
      centre: Offset(50, 80),
      radius: 20,
    ),
    target: const ConstellationActivityCircle(
      centre: Offset(250, 80),
      radius: 20,
    ),
    viewport: const Rect.fromLTWH(0, 0, 320, 200),
    edgeDrawn: true,
  )!;
  final timeline = ConstellationActivityTimeline(
    resolve: (start) {
      starts.add(start);
      return route;
    },
  );
  addTearDown(timeline.dispose);
  return timeline;
}

typedef _Read = ({
  Duration at,
  List<String> ids,
  bool replay,
  Completer<ConstellationActivityAnswer> answer,
});

/// Server time is slot + 5 s at creation and advances with the elapsed clock.
/// Only the test completes reads, including those from previous generations.
class ActivityField implements ConstellationActivityPort {
  ActivityField(
    this._connect, {
    int start = 0,
    this.ids = _ids,
    this.onScreen = const {},
  }) : origin = _s(start),
       clock = FakeElapsedClockPort(_s(start));

  final ConnectActivity _connect;
  ActivityConnection? _connection;
  final Duration origin;
  final FakeElapsedClockPort clock;
  final wakeUp = FakeWakeUpPort();
  final reads = <_Read>[];
  final starts = <ConstellationActivityStart>[];
  late final ConstellationActivityTimeline timeline;
  late final ConstellationActivityCase activity;
  int outputChanges = 0;
  final _disabled = <_Gate>{};
  bool get accountReady => !_disabled.contains(_Gate.accountReady);
  bool get visible => !_disabled.contains(_Gate.visible);
  bool get tickersEnabled => !_disabled.contains(_Gate.tickersEnabled);
  bool get mapMode => !_disabled.contains(_Gate.mapMode);
  bool get settingOn => !_disabled.contains(_Gate.settingOn);
  bool get reduceMotion => _disabled.contains(_Gate.noReducedMotion);
  String viewer = _own.personId;
  List<String> ids;
  Set<String> onScreen;
  Set<ConstellationActivityPair> allowed = _pairs;

  // The Field store exposes a single effective visibility to live activity.
  void setVisibility({required bool screen, required bool tab}) {
    if (screen && tab) {
      _disabled.remove(_Gate.visible);
    } else {
      _disabled.add(_Gate.visible);
    }
  }

  Future<void> start({ConstellationActivityPort? port}) async {
    activity = ConstellationActivityCase(port ?? this, clock);
    timeline = _timeline(starts);
    timeline.nextDeadline.addListener(_onOutput);
    timeline.repaint.addListener(_onOutput);
    _connection = _connect(this);
    addTearDown(dispose);
    await pumpEventQueue();
  }

  void _onOutput() => outputChanges++;

  Duration get deadline {
    final due = timeline.nextDeadline.value;
    expect(due, isNotNull, reason: 'the live answer must schedule a start');
    return due!;
  }

  void update() => _connection?.update();

  void dispose() {
    final connection = _connection;
    _connection = null;
    connection?.dispose();
  }

  /// Drive only the deadlines advertised by the output, not a second planner.
  Future<void> expectStarts(List<ConstellationActivityPair> expected) async {
    for (final pair in expected) {
      final due = timeline.nextDeadline.value;
      expect(due, isNotNull, reason: 'missing start for $pair');
      await tickAt(due!);
      expect(_pair(timeline.impulses.single.event), pair);
    }
    expect(starts.map((start) => _pair(start.event)), expected);
    expect(timeline.nextDeadline.value, isNull, reason: 'extra planned start');
  }

  @override
  Future<ConstellationActivityAnswer> fetchActivity({
    required List<String> beaconIds,
    required bool replay,
  }) {
    final answer = Completer<ConstellationActivityAnswer>();
    reads.add((
      at: clock.elapsed,
      ids: List.of(beaconIds),
      replay: replay,
      answer: answer,
    ));
    return answer.future;
  }

  void expectReads(List<int> seconds) {
    expect(
      reads.map((r) => r.at).toList(),
      seconds.map(_s).toList(),
      reason: 'elapsed times of live reads',
    );
    expect(reads.map((r) => r.replay), everyElement(isFalse));
  }

  Future<void> answer(
    int index, [
    List<ConstellationActivityEvent> events = const [],
  ]) async {
    final read = reads[index];
    read.answer.complete((
      asOf: _slot.add(_s(5) + read.at - origin),
      events: events,
    ));
    await pumpEventQueue();
  }

  Future<void> failRead(int index, Object error) async {
    reads[index].answer.completeError(error);
    await pumpEventQueue();
  }

  Future<void> at(int seconds) => advanceTo(_s(seconds));

  Future<void> advanceTo(Duration target) async {
    expect(target, greaterThanOrEqualTo(clock.elapsed));
    await Future<void>.delayed(Duration.zero);
    while (clock.elapsed < target) {
      final left = target - clock.elapsed;
      final step = left > _s(1) ? _s(1) : left;
      clock.advance(step);
      wakeUp.elapse(step);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> tickAt(Duration due) async {
    await advanceTo(due);
    timeline.tick(clock.elapsed);
  }
}

/// Baseline before the session library exists: exercise the client's actual
/// one-shot live read, including the HTTP/Ferry path in the wire scenario.
/// It has no lifecycle. Do not emulate polling, filtering or planning here.
/// The *_test.dart entry point runs these same tests with the typed session.
void main() => checkLiveActivity((field) {
  unawaited(field.activity.fetch(beaconIds: field.ids, replay: false));
  return null;
});

typedef ActivityConnection = ({
  void Function() update,
  void Function() dispose,
});
typedef ConnectActivity = ActivityConnection? Function(ActivityField field);

void checkLiveActivity(ConnectActivity connect) {
  ActivityField newField({
    int start = 0,
    List<String> ids = _ids,
    Set<String> onScreen = const {},
  }) => ActivityField(connect, start: start, ids: ids, onScreen: onScreen);

  group('live polling', () {
    test(
      'reads immediately and every 40 seconds from start, not from answers',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.at(9);
        await field.answer(0);
        await field.at(39);
        field.expectReads([0]);
        await field.at(40);
        field.expectReads([0, 40]);
        await field.at(73);
        await field.answer(1);
        await field.at(79);
        field.expectReads([0, 40]);
        await field.at(80);
        field.expectReads([0, 40, 80]);
      },
    );

    test(
      'skips rather than queues the poll missed by a 55 second read',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.at(40);
        field.expectReads([0]);
        expect(field.reads.where((r) => !r.answer.isCompleted), hasLength(1));
        await field.at(55);
        field.expectReads([0]);
        await field.answer(0);
        await field.at(79);
        field.expectReads([0]);
        await field.at(80);
        field.expectReads([0, 80]);
        await field.answer(1);
        await field.at(120);
        field.expectReads([0, 80, 120]);
      },
    );

    test(
      'empty maps wait for the next poll; map changes only update its inputs',
      () async {
        final field = newField(ids: []);
        await field.start();
        field.expectReads([]);
        await field.at(45);
        field
          ..expectReads([])
          ..ids = ['X']
          ..update();
        await field.at(79);
        field.expectReads([]);
        await field.at(80);
        field.expectReads([80]);
        expect(field.reads.single.ids, ['X']);
        await field.answer(0);
        await field.at(90);
        field
          ..ids = ['Z', 'Y']
          ..update();
        await field.at(100);
        field
          ..allowed = {_b, _c}
          ..update();
        await field.at(119);
        field.expectReads([80]);
        await field.at(120);
        field.expectReads([80, 120]);
        expect(field.reads.last.ids, unorderedEquals(['Y', 'Z']));
      },
    );

    test(
      'sends all 400 at the limit and a stable visible-first 400 above it',
      () async {
        final ids = List.generate(
          425,
          (i) => 'B${i.toString().padLeft(3, '0')}',
        );
        final visible = {ids.last, ids[211], ids[409]};
        final field = newField(ids: ids, onScreen: visible);
        await field.start();
        field.expectReads([0]);
        final first = field.reads.single.ids;
        expect(first, hasLength(400));
        expect(first.toSet(), hasLength(400));
        expect(ids, containsAll(first));
        expect(first.take(visible.length), unorderedEquals(visible));
        await field.answer(0);
        final reversed = newField(
          ids: ids.reversed.toList(),
          onScreen: visible.toList().reversed.toSet(),
        );
        await reversed.start();
        reversed.expectReads([0]);
        expect(reversed.reads.single.ids, first);
        final exact = ids.skip(25).toList();
        field
          ..ids = exact
          ..update();
        await field.at(40);
        field.expectReads([0, 40]);
        expect(field.reads.last.ids, unorderedEquals(exact));
      },
    );

    test(
      'disposal cancels the wake-up and discards an outstanding answer',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.answer(0);
        await field.at(40);
        field.expectReads([0, 40]);
        expect(field.reads.last.answer.isCompleted, isFalse);
        field.dispose();
        expect(field.wakeUp.pendingCount, 0);
        final changes = field.outputChanges;
        await field.answer(1, [_event(_a, 40)]);
        await field.at(160);
        expect(field.outputChanges, changes);
        expect(field.starts, isEmpty);
        expect(field.timeline.nextDeadline.value, isNull);
        expect(field.wakeUp.pendingCount, 0);
        field.expectReads([0, 40]);
      },
    );
  });

  group('live conditions', () {
    for (final (gate, name, screen, tab) in [
      for (final gate in _Gate.values)
        if (gate != _Gate.visible) (gate, gate.name, true, true),
      (_Gate.visible, 'screen visibility', false, true),
      (_Gate.visible, 'tab or app visibility', true, false),
      (_Gate.visible, 'both visibility sources', false, false),
    ]) {
      test(
        'losing $name immediately clears active and pending impulses, '
        'ignores the open read and waits for return',
        () async {
          final field = newField();
          await field.start();
          final timeline = field.timeline;
          field.expectReads([0]);
          await field.answer(0, [_event(_a), _event(_b)]);
          await field.tickAt(field.deadline);
          field.expectReads([0, 40]);
          expect(timeline.impulses, hasLength(1));
          expect(timeline.isAnimating, isTrue);
          expect(timeline.nextDeadline.value, isNotNull);
          var repaints = 0;
          timeline.repaint.addListener(() => repaints++);
          if (gate == _Gate.visible) {
            field.setVisibility(screen: screen, tab: tab);
          } else {
            field._disabled.add(gate);
          }
          field.update();
          expect(field.wakeUp.pendingCount, 0);
          expect(timeline.impulses, isEmpty);
          expect(timeline.isAnimating, isFalse);
          expect(timeline.nextDeadline.value, isNull);
          expect(repaints, greaterThan(0));
          final stopped = field.clock.elapsed;
          final changes = field.outputChanges;
          await field.answer(1, [_event(_c, 40)]);
          expect(field.outputChanges, changes);
          expect(timeline.nextDeadline.value, isNull);
          expect(timeline.impulses, isEmpty);
          await field.advanceTo(stopped + _s(120));
          field.expectReads([0, 40]);
          expect(field.wakeUp.pendingCount, 0);
          if (gate == _Gate.visible) {
            field.setVisibility(screen: true, tab: true);
          } else {
            field._disabled.remove(gate);
          }
          field.update();
          await pumpEventQueue();
          expect(field.reads.map((r) => r.at), [
            _s(0),
            _s(40),
            stopped + _s(120),
          ]);
          expect(field.reads.last.replay, isFalse);
        },
      );
    }

    for (final (hidden, screen, tab) in const [
      ('the screen', false, true),
      ('the tab or app', true, false),
      ('both the screen and tab', false, false),
    ]) {
      test(
        'starts with $hidden hidden and waits for full visibility',
        () async {
          final field = newField()..setVisibility(screen: screen, tab: tab);
          await field.start();
          field.expectReads([]);
          expect(field.wakeUp.pendingCount, 0);
          await field.at(120);
          field.expectReads([]);
          if (!screen && !tab) {
            field
              ..setVisibility(screen: true, tab: false)
              ..update();
            await pumpEventQueue();
            field.expectReads([]);
            expect(field.wakeUp.pendingCount, 0);
          }
          field
            ..setVisibility(screen: true, tab: true)
            ..update();
          await pumpEventQueue();
          field.expectReads([120]);
        },
      );
    }

    test(
      'only restoring the last condition restarts the 40 second cadence',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.answer(0);
        await field.at(5);
        field._disabled.addAll([_Gate.visible, _Gate.settingOn]);
        field.update();
        await field.at(12);
        field._disabled.remove(_Gate.visible);
        field.update();
        await field.at(61);
        field.expectReads([0]);
        expect(field.wakeUp.pendingCount, 0);
        field._disabled.clear();
        field.update();
        await pumpEventQueue();
        field.expectReads([0, 61]);
        await field.answer(1);
        await field.at(100);
        field.expectReads([0, 61]);
        await field.at(101);
        field.expectReads([0, 61, 101]);
      },
    );

    for (final outcome in ['events', 'an error']) {
      test(
        'stale $outcome cannot release the new generation’s open read',
        () async {
          final field = newField();
          await field.start();
          field.expectReads([0]);
          await field.at(5);
          field._disabled.addAll(_Gate.values);
          field.update();
          await field.at(10);
          field._disabled.clear();
          field.update();
          await pumpEventQueue();
          field.expectReads([0, 10]);
          final changes = field.outputChanges;
          if (outcome == 'events') {
            await field.answer(0, [_event(_a)]);
          } else {
            await field.failRead(0, const ConnectionUplinkException());
          }
          expect(field.outputChanges, changes);
          expect(field.starts, isEmpty);
          await field.at(50);
          field.expectReads([0, 10]);
          await field.answer(1, [_event(_b, 10)]);
          await field.expectStarts([_b]);
          await field.at(90);
          field.expectReads([0, 10, 90]);
        },
      );
    }
  });

  group('return to the Field', () {
    for (final (back, description) in const [
      (120, 'return before the due time keeps the original start'),
      (152, 'return after the due time drops the start even if still fresh'),
    ]) {
      test(
        description,
        () async {
          final field = newField(start: 100);
          await field.start();
          final timeline = field.timeline;
          field.expectReads([100]);
          await field.answer(0, [_event(_a)]);
          final due = field.deadline;
          expect(due, _betweenSeconds(145, 150));
          await field.at(110);
          field._disabled.add(_Gate.visible);
          field.update();
          expect(timeline.nextDeadline.value, isNull);
          await field.at(back);
          field._disabled.clear();
          field.update();
          await pumpEventQueue();
          field.expectReads([100, back]);
          await field.answer(1, [_event(_a)]);
          if (back == 120) {
            expect(timeline.nextDeadline.value, due);
            await field.tickAt(due);
            expect(_pair(timeline.impulses.single.event), _a);
          } else {
            expect(timeline.nextDeadline.value, isNull);
            timeline.tick(field.clock.elapsed);
            expect(timeline.impulses, isEmpty);
          }
        },
      );
    }

    test(
      'one answer after return hands off only the event due after return',
      () async {
        final field = newField(start: 100).._disabled.add(_Gate.visible);
        await field.start();
        await field.at(152);
        field._disabled.clear();
        field.update();
        await pumpEventQueue();
        field.expectReads([152]);
        // asOf = slot + 57 s. Alice is past due but not past slot + 60 s.
        await field.answer(0, [_event(_b, 10), _event(_a)]);
        await field.expectStarts([_b]);
        expect(field.starts.single.at, _betweenSeconds(155, 160));
      },
    );

    test(
      'return cutoff uses the event offset, not the later answer time',
      () async {
        // Observe the identity's due time in an uninterrupted session. The
        // returning session encounters this identity only after it resumes.
        final uninterrupted = newField(start: 100);
        await uninterrupted.start();
        uninterrupted.expectReads([100]);
        await uninterrupted.answer(0, [_event(_a)]);
        final due = uninterrupted.deadline;
        expect(due, _betweenSeconds(145, 150));
        uninterrupted.dispose();
        final field = newField(start: 100);
        await field.start();
        field.expectReads([100]);
        await field.answer(0);
        await field.at(110);
        field._disabled.add(_Gate.visible);
        field.update();
        await field.advanceTo(due - const Duration(milliseconds: 1));
        field._disabled.clear();
        field.update();
        await pumpEventQueue();
        expect(field.reads, hasLength(2));
        expect(field.reads.last.at, field.clock.elapsed);
        await field.advanceTo(due + const Duration(milliseconds: 200));
        await field.answer(1, [_event(_a)]);
        field.timeline.tick(field.clock.elapsed);
        expect(_pair(field.timeline.impulses.single.event), _a);
        expect(field.timeline.nextDeadline.value, isNull);
      },
    );

    test(
      'pacing cannot rescue events whose own deadlines predate return',
      () async {
        const sameObject = (personId: 'Bob', beaconId: 'X');
        final field = newField(start: 100)
          ..allowed = {_a, sameObject, _c}
          .._disabled.add(_Gate.mapMode);
        await field.start();
        await field.advanceTo(const Duration(milliseconds: 150500));
        field._disabled.clear();
        field.update();
        await pumpEventQueue();
        expect(field.reads.map((r) => r.at), [field.clock.elapsed]);
        // Both X events are due by 150, regardless of spacing. The Z
        // event is due between 155 and 160, after the return at 150.5.
        await field.answer(0, [_event(_c, 10), _event(sameObject), _event(_a)]);
        await field.expectStarts([_c]);
        expect(field.starts.single.at, _betweenSeconds(155, 160));
      },
    );

    test(
      'account changes clear both kinds of impulse before either read finishes',
      () async {
        final field = newField();
        await field.start();
        final timeline = field.timeline;
        field.expectReads([0]);
        await field.answer(0, [_event(_a), _event(_b)]);
        await field.tickAt(field.deadline);
        field.expectReads([0, 40]);
        expect(timeline.impulses, hasLength(1));
        expect(timeline.nextDeadline.value, isNotNull);
        field
          ..viewer = _c.personId
          ..update();
        expect(timeline.impulses, isEmpty);
        expect(timeline.nextDeadline.value, isNull);
        await pumpEventQueue();
        expect(field.reads.map((r) => r.at), [
          _s(0),
          _s(40),
          field.clock.elapsed,
        ]);
        await field.answer(2, [_event(_own, 40)]);
        final next = field.deadline;
        await field.answer(1, [_event(_a, 30)]);
        expect(timeline.nextDeadline.value, next);
        await field.tickAt(next);
        expect(_pair(timeline.impulses.single.event), _own);
      },
    );

    test(
      'an account switch forgets identities, ignores the old read and changes viewer',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.answer(0, [_event(_a)]);
        expect(field.deadline, _betweenSeconds(45, 50));
        await field.at(41);
        field
          ..expectReads([0, 40])
          ..viewer = _b.personId
          ..update();
        await pumpEventQueue();
        field.expectReads([0, 40, 41]);
        final changes = field.outputChanges;
        await field.answer(1, [_event(_c, 40)]);
        expect(field.outputChanges, changes);
        await field.answer(2, [_event(_b, 40), _event(_own, 30), _event(_a)]);
        await field.expectStarts([_a, _own]);
        await field.at(80);
        field.expectReads([0, 40, 41]);
        await field.at(81);
        field.expectReads([0, 40, 41, 81]);
      },
    );
  });

  group('live hand-offs', () {
    test(
      'overlapping answers hand off the same person, Request and slot once',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.answer(0, [_event(_a)]);
        expect(field.deadline, _betweenSeconds(45, 50));
        await field.at(40);
        field.expectReads([0, 40]);
        await field.answer(1, [_event(_b, 40), _event(_a)]);
        await field.expectStarts([_a, _b]);
        expect(field.starts.first.event.slot, _slot);
      },
    );

    test(
      'skips the viewer but not another person on a different Request',
      () async {
        final field = newField();
        await field.start();
        field.expectReads([0]);
        await field.answer(0, [_event(_own), _event(_a)]);
        await field.expectStarts([_a]);
      },
    );

    test(
      'checks the pair, not just its endpoints, against the map at answer time',
      () async {
        const crossed = (personId: 'Alice', beaconId: 'Y');
        final field = newField()..allowed = {_a, _b, crossed};
        await field.start();
        field
          ..expectReads([0])
          ..allowed = {_a, _b}
          ..update();
        await field.answer(0, [_event(crossed), _event(_a)]);
        field.expectReads([0]);
        await field.expectStarts([_a]);
      },
    );

    test(
      'a revoked plan never plays, even if allowed again; other plans survive',
      () async {
        final field = newField();
        await field.start();
        final timeline = field.timeline;
        field.expectReads([0]);
        // Alice is due at 35–40 s, Bob at 45–50 s.
        await field.answer(0, [_event(_b), _event(_a, -10)]);
        final alice = field.deadline;
        expect(alice, _betweenSeconds(35, 40));
        field
          ..allowed = {_b}
          ..update();
        final bob = field.deadline;
        expect(bob, _betweenSeconds(45, 50));
        field
          ..allowed = _pairs
          ..update();
        expect(timeline.nextDeadline.value, bob);
        await field.tickAt(alice);
        expect(timeline.impulses, isEmpty);
        await field.at(40);
        field.expectReads([0, 40]);
        await field.answer(1, [_event(_b), _event(_a, -10)]);
        expect(timeline.nextDeadline.value, bob);
        await field.tickAt(bob);
        expect(_pair(timeline.impulses.single.event), _b);
      },
    );

    test(
      'revoking an active pair removes it without a frame and leaves the next start',
      () async {
        final field = newField();
        await field.start();
        final timeline = field.timeline;
        field.expectReads([0]);
        await field.answer(0, [_event(_b), _event(_a, -10)]);
        await field.tickAt(field.deadline);
        expect(_pair(timeline.impulses.single.event), _a);
        final next = field.deadline;
        field
          ..allowed = {_b}
          ..update();
        expect(timeline.impulses, isEmpty);
        expect(timeline.isAnimating, isFalse);
        expect(timeline.nextDeadline.value, next);
        await field.tickAt(next);
        expect(_pair(timeline.impulses.single.event), _b);
      },
    );
  });

  group('silent live failures', () {
    for (final (kind, error) in const [
      ('offline', ConnectionUplinkException()),
      ('rate limited', RemoteApiException('Too many requests', code: '1005')),
      (
        'retry after 90 seconds',
        RemoteApiRetryLaterException(Duration(seconds: 90)),
      ),
    ]) {
      test(
        '$kind: no output or immediate retry, next read at 40 seconds',
        () => _expectNoUncaughtErrors(() async {
          final field = newField();
          await field.start();
          field.expectReads([0]);
          final before = field.outputChanges;
          await field.at(7);
          await field.failRead(0, error);
          await field.at(39);
          field.expectReads([0]);
          expect(field.outputChanges, before);
          await field.at(40);
          field.expectReads([0, 40]);
          expect(field.outputChanges, before);
          await field.answer(1, [_event(_a, 40)]);
          await field.expectStarts([_a]);
        }),
      );

      test(
        '$kind: a previous plan still becomes an impulse at its deadline',
        () => _expectNoUncaughtErrors(() async {
          final field = newField();
          await field.start();
          final timeline = field.timeline;
          field.expectReads([0]);
          await field.answer(0, [_event(_a)]);
          final due = field.deadline;
          expect(due, _betweenSeconds(45, 50));
          await field.at(40);
          field.expectReads([0, 40]);
          final beforeFailure = field.outputChanges;
          await field.failRead(1, error);
          expect(field.outputChanges, beforeFailure);
          expect(timeline.nextDeadline.value, due);
          await field.tickAt(due);
          expect(_pair(timeline.impulses.single.event), _a);
          await field.at(80);
          field.expectReads([0, 40, 80]);
        }),
      );
    }
  });

  test(
    'a live ConstellationActivityFetch response lights its person and Request on the timeline',
    () async {
      final field = newField(ids: ['Y']);
      final server = constellationActivityServer(
        (call, attempt) => constellationActivityJson(
          asOf: '2031-03-04T10:00:25.000Z',
          events: [
            constellationActivityEventJson(
              'Bob',
              'Y',
              '2031-03-04T10:00:00.000Z',
            ),
          ],
        ),
      );
      await withRemote(server.client, (remote) async {
        await field.start(port: ConstellationActivityRepository(remote));
        final timeline = field.timeline;
        expect(server.calls.map((c) => c.operation), [
          constellationActivityOperation,
        ]);
        expect(server.calls.single.vars, {
          'beaconIds': ['Y'],
          'replay': false,
        });
        final due = field.deadline;
        expect(due, _betweenSeconds(25, 30));
        expect(timeline.impulses, isEmpty);
        await field.tickAt(due);
        final event = timeline.impulses.single.event;
        expect(_pair(event), _b);
        expect(event.slot, _slot);
        expect(server.calls, hasLength(1));
      });
    },
  );
}
