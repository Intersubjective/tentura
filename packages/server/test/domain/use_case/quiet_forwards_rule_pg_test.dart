@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _window = Duration(days: 28);
const _offer = [(quietSender, kindRequest)];

/// When the forwards of one person start to go unnoticed: three misses in a
/// row, or two «Not for me», within 28 days, counted per viewer, sender and
/// kind of item. Every decision goes through the production operations and
/// every silence through the production sweep, on a real Postgres. Automatic
/// quiet is off here, so a reached threshold shows as one pending offer.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_RULE_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_rule',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  Future<void> expectOffered(List<(String, int)> offers, {String? reason}) =>
      app.state().then((state) {
        expect(state.offered, offers, reason: reason);
        expect(state.quiets, isEmpty, reason: 'automatic quiet is off');
      });

  /// Requests forwarded and past their deadline at the given times, swept in
  /// that order of arrival at the server.
  Future<void> silences(
    List<({int outcome, DateTime at, DateTime deadline})> contacts, {
    bool sweepEach = false,
  }) async {
    for (final contact in contacts) {
      final item = await app.overdue(
        contact.outcome,
        at: contact.at,
        deadline: contact.deadline,
      );
      if (sweepEach) {
        await app.sweep();
        expect(await app.outcome(item), contact.outcome);
      }
    }
    await app.sweep();
  }

  group('Contacts of one sender and kind, one a day:', () {
    const sequences = <String, (List<int>, bool)>{
      'three removals': ([4, 4, 4], true),
      'two removals': ([4, 4], false),
      'opened and silent, passed over, removed': ([6, 7, 4], true),
      'a silence that proves nothing neither counts nor interrupts': (
        [4, 8, 4, 4],
        true,
      ),
      'silences that prove nothing are no misses': ([4, 8, 8, 4], false),
      'an old «ignored» contact neither counts nor interrupts': (
        [4, 3, 4, 4],
        true,
      ),
      'old «ignored» contacts are no misses': ([4, 3, 3, 4], false),
      'watching, waiting and cancelled forwards neither count nor '
          'interrupt': (
        [4, 3, stepWatching, stepUnresolved, stepCancelled, 4, 4],
        true,
      ),
      'watching, waiting and cancelled forwards are no misses': (
        [4, stepWatching, stepUnresolved, stepCancelled, 4],
        false,
      ),
      "«Can't help» is an answer": ([4, 2, 4, 4], false),
      "three misses after «Can't help»": ([4, 2, 4, 4, 4], true),
      'offering help is an answer': ([4, 4, 1, 4, 4], false),
      'two «Not for me» in a row': ([5, 5], true),
      'one «Not for me»': ([5], false),
      'two «Not for me» with other contacts between them': (
        [5, 8, 8, 8, 5],
        true,
      ),
      'an answer clears the first «Not for me» too': ([5, 1, 5], false),
      "«Can't help» clears the first «Not for me» too": ([5, 2, 5], false),
      'two «Not for me» after an answer': ([5, 1, 5, 5], true),
      'one «Not for me» counts as an ordinary miss': ([4, 5, 4], true),
      'a «Not for me» is one miss, not two': ([5, 4], false),
    };
    for (final MapEntry(key: name, value: (steps, reached))
        in sequences.entries) {
      test('$name: ${reached ? 'one offer' : 'no offer'}', () async {
        await app.playAll(steps.sublist(0, steps.length - 1));
        await expectOffered(const [], reason: 'before the last contact');

        await app.play(steps.last);

        await expectOffered(reached ? _offer : const []);
      });
    }

    test('the same outcomes from two senders are not added up', () async {
      await app.playAll([4, 4]);
      await app.playAll([4, 4, 5], sender: quietSecondSender);
      await expectOffered(const [(quietSecondSender, kindRequest)]);
    });
  });

  group('Requests and Posts', () {
    test('are counted apart: two misses of one and one of the other reach '
        'nothing', () async {
      await app.playAll([4, 4]);
      await app.play(4, kind: kindPost);
      await expectOffered(const []);

      await app.playAll([4, 4], kind: kindPost);
      await expectOffered(const [(quietSender, kindPost)]);
    });

    test('«Not for me» on one of each reaches nothing', () async {
      await app.play(5);
      await app.play(5, kind: kindPost);
      await expectOffered(const []);
    });

    test('an answer in a Post leaves the misses of Requests alone', () async {
      await app.playAll([4, 4]);
      await app.play(1, kind: kindPost);
      await app.play(4);
      await expectOffered(_offer);
    });
  });

  group('The 28 days between the first and the last miss', () {
    for (final (extra, reached) in [
      (Duration.zero, true),
      (const Duration(microseconds: 1), false),
    ]) {
      test('$_window plus ${extra.inMicroseconds} µs of silence: '
          '${reached ? 'one offer' : 'no offer'}', () async {
        final last = DateTime.now().toUtc().subtract(const Duration(days: 3));
        final first = last.subtract(_window + extra);
        await silences([
          for (final deadline in [
            first,
            last.subtract(const Duration(days: 10)),
            last,
          ])
            (
              outcome: outcomeOpenedSilent,
              at: deadline.subtract(const Duration(days: 2)),
              deadline: deadline,
            ),
        ]);
        await expectOffered(reached ? _offer : const []);
      });
    }

    test('do not move with a late sweep: misses that lie within 28 days count '
        'however long ago they were', () async {
      final last = DateTime.now().toUtc().subtract(const Duration(days: 60));
      await silences([
        for (final days in [27, 10, 0])
          (
            outcome: outcomeOpenedSilent,
            at: last.subtract(Duration(days: days + 2)),
            deadline: last.subtract(Duration(days: days)),
          ),
      ]);
      await expectOffered(_offer);
    });

    test('a sweep that runs late does not bring distant misses '
        'together', () async {
      final last = DateTime.now().toUtc().subtract(const Duration(days: 3));
      await silences([
        for (final days in [40, 20, 0])
          (
            outcome: outcomeOpenedSilent,
            at: last.subtract(Duration(days: days + 2)),
            deadline: last.subtract(Duration(days: days)),
          ),
      ]);
      await expectOffered(const []);
    });

    // A decision takes the time of its own call, so the second is always
    // later than the first by the time passed and a little more.
    for (final (passed, reached) in [
      (_window - const Duration(minutes: 1), true),
      (_window, false),
    ]) {
      test('two «Not for me» ${passed.inMinutes} minutes and a moment apart: '
          '${reached ? 'one offer' : 'no offer'}', () async {
        await app.notForMe(await app.forward());
        await app.pass(passed);
        await app.notForMe(await app.forward());
        await expectOffered(reached ? _offer : const []);
      });
    }

    test('three removals spread over more than 28 days reach nothing, a '
        'fourth soon after does', () async {
      await app.remove(await app.forward());
      await app.passDays(20);
      await app.remove(await app.forward());
      await app.passDays(20);
      await app.remove(await app.forward());
      await expectOffered(const []);

      await app.remove(await app.forward());
      await expectOffered(_offer);
    });
  });

  group('Silences about forwards delivered on one UTC day', () {
    final day = DateTime.now().toUtc().subtract(const Duration(days: 12));
    DateTime at(int days, int hour, [int minute = 0]) =>
        DateTime.utc(day.year, day.month, day.day + days, hour, minute);
    ({int outcome, DateTime at, DateTime deadline}) silence(
      int outcome,
      DateTime at, [
      int hours = 72,
    ]) => (outcome: outcome, at: at, deadline: at.add(Duration(hours: hours)));

    test('are one miss together, and misses of two other days complete the '
        'three', () async {
      await silences([
        silence(outcomeOpenedSilent, at(0, 9)),
        silence(outcomePassedOver, at(0, 12)),
        silence(outcomeOpenedSilent, at(0, 15)),
      ]);
      await expectOffered(const []);

      await silences([silence(outcomeOpenedSilent, at(1, 9))]);
      await expectOffered(const [], reason: 'two days, two misses');

      await silences([silence(outcomePassedOver, at(2, 12))]);
      await expectOffered(_offer);
    });

    for (final (name, first, second, reached) in [
      ('23:59 and 00:01 are two days', at(0, 23, 59), at(1, 0, 1), true),
      ('00:01 and 23:59 are one day', at(0, 0, 1), at(0, 23, 59), false),
    ]) {
      test(name, () async {
        await silences([
          silence(outcomeOpenedSilent, first),
          silence(outcomeOpenedSilent, second),
          silence(outcomeOpenedSilent, at(3, 9)),
        ]);
        await expectOffered(reached ? _offer : const []);
      });
    }

    test('the day is that of delivery, not that of the deadline', () async {
      // Three deliveries on three days whose deadlines fall on one day.
      await silences([
        silence(outcomeOpenedSilent, at(0, 9)),
        silence(outcomeOpenedSilent, at(1, 9), 49),
        silence(outcomeOpenedSilent, at(2, 9), 26),
      ]);
      await expectOffered(_offer);
    });

    test('a removal on that day is a miss of its own', () async {
      await silences([
        silence(outcomeOpenedSilent, at(0, 9)),
        silence(outcomeOpenedSilent, at(0, 10)),
      ]);
      for (final hour in [11, 12]) {
        await app.remove(await app.forward(at: at(0, hour)));
      }
      await expectOffered(_offer);
    });
  });

  test('three removals of forwards delivered the same day are three '
      'misses', () async {
    final items = [for (var i = 0; i < 3; i++) await app.forward()];
    await app.remove(items[0]);
    await app.remove(items[1]);
    await expectOffered(const []);
    await app.remove(items[2]);
    await expectOffered(_offer);
  });

  group('Turning a removal into «Not for me»', () {
    test('once or repeatedly stays one miss and one «Not for me»', () async {
      final item = await app.forward();
      final decision = await app.remove(item);
      for (var i = 0; i < 3; i++) {
        await app.upgrade(decision);
      }
      await app.notForMe(item);
      expect(await app.outcome(item), outcomeNotForMe);
      await expectOffered(const []);

      await app.play(4);
      await expectOffered(const [], reason: 'two misses');
      await app.play(4);
      await expectOffered(_offer, reason: 'three misses');
    });

    test('of a second item reaches two «Not for me»', () async {
      await app.play(5);
      final decision = await app.remove(await app.forward());
      await expectOffered(const []);
      await app.upgrade(decision);
      await expectOffered(_offer);
    });
  });

  group('However late and in whatever order the sweep comes', () {
    final now = DateTime.now().toUtc();
    // No two waits overlap: an item opened during another's would make the
    // viewer pass that one over.
    final overdue = [
      for (final (outcome, days) in [(6, 20), (7, 16), (8, 12), (6, 8)])
        (
          outcome: outcome,
          at: now.subtract(Duration(days: days)),
          deadline: now.subtract(Duration(days: days - 3)),
        ),
    ];
    for (final (name, order, each) in [
      ('all at once', overdue, false),
      ('one by one as they fall due', overdue, true),
      ('one by one, the latest first', [...overdue.reversed], true),
      (
        'one by one, the middle ones last',
        [overdue[3], overdue[0], overdue[2], overdue[1]],
        true,
      ),
    ]) {
      test('$name: one offer', () async {
        await silences(order, sweepEach: each);
        await expectOffered(_offer);
      });
    }

    test('a miss recorded late keeps its place before an answer given in the '
        'meantime', () async {
      // Due before the answer, swept only after it and after two removals.
      await app.overdue(
        outcomeOpenedSilent,
        at: now.subtract(const Duration(days: 9)),
        deadline: now.subtract(const Duration(days: 5)),
      );
      await app.offerHelp(await app.forward());
      await app.remove(await app.forward());
      await app.remove(await app.forward());
      await app.sweep();
      await expectOffered(const []);

      await app.remove(await app.forward());
      await expectOffered(_offer);
    });
  });

  group('At one and the same instant the forward with the lower id comes '
      'first:', () {
    const answered = 'Fquiettie0005';

    // One transaction has one time. The two writes are those the app makes
    // through Hasura and the help offer's own insert.
    Future<void> together(List<String> misses, List<String> order) async {
      final beacons = <String, String>{
        for (final edge in [...misses, answered])
          edge: (await app.forward(edge: edge)).beacon,
      };
      await app.db.runTx((tx) async {
        for (final edge in order) {
          final beacon = beacons[edge]!;
          if (edge == answered) {
            await tx.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status)
VALUES ('$beacon', '$quietViewer', '', 0)
''');
          } else {
            await dismissPlainly(tx, userId: quietViewer, beaconId: beacon);
          }
        }
      });
      final at = await app.db.execute(
        'SELECT DISTINCT contact_resolved_at FROM public.beacon_forward_edge',
      );
      expect(at, hasLength(1), reason: 'all decided at one instant');
    }

    const after = ['Fquiettie0006', 'Fquiettie0007', 'Fquiettie0008'];
    const before = ['Fquiettie0002', 'Fquiettie0003', 'Fquiettie0004'];
    for (final (name, misses, reached) in [
      ('three misses after the answer', after, true),
      ('three misses before the answer', before, false),
      (
        'one miss before the answer and two after it',
        ['Fquiettie0002', 'Fquiettie0006', 'Fquiettie0007'],
        false,
      ),
    ]) {
      for (final (how, order) in [
        ('the answer written first', [answered, ...misses]),
        ('the answer written last', [...misses.reversed, answered]),
        (
          'the answer written in between',
          [misses[2], answered, misses[0], misses[1]],
        ),
      ]) {
        test('$name, $how', () async {
          await together(misses, order);
          await expectOffered(reached ? _offer : const []);
        });
      }
    }

    test('three silences with one deadline are three misses in either '
        'order', () async {
      for (final ids in [
        after,
        [...after.reversed],
      ]) {
        await app.reset();
        final deadline = DateTime.now().toUtc().subtract(
          const Duration(days: 2),
        );
        for (final (i, id) in ids.indexed) {
          await app.overdue(
            outcomeOpenedSilent,
            edge: id,
            at: deadline.subtract(Duration(days: i + 1)),
            deadline: deadline,
          );
          await app.sweep();
        }
        await expectOffered(_offer, reason: '$ids');
      }
    });
  });

  group('An answer', () {
    final answers = <String, (int, Future<void> Function(Forwarded))>{
      'offering help': (kindRequest, (item) => app.offerHelp(item)),
      'forwarding a Request on': (kindRequest, (item) => app.forwardOn(item)),
      "«Can't help»": (kindRequest, (item) => app.cantHelp(item)),
      'forwarding a Post on': (kindPost, (item) => app.forwardOn(item)),
      'the first message in a Post': (
        kindPost,
        (item) => app.writeInPost(item),
      ),
      'the first reaction in a Post': (
        kindPost,
        (item) => app.reactInPost(item),
      ),
    };
    for (final MapEntry(key: name, value: (kind, answer)) in answers.entries) {
      test('by $name clears both counts', () async {
        await app.playAll([5, 4], kind: kind);
        await answer(await app.forward(kind: kind));
        await app.passDays(1);

        await app.play(5, kind: kind);
        await expectOffered(const [], reason: 'two «Not for me», one cleared');
        await app.play(4, kind: kind);
        await expectOffered(const [], reason: 'four misses, two cleared');
        await app.play(4, kind: kind);
        await expectOffered([(quietSender, kind)]);
      });

      test('by $name withdraws the pending offer of that kind '
          'only', () async {
        final other = kind == kindPost ? kindRequest : kindPost;
        await app.playAll([4, 4, 4], kind: kind);
        await app.playAll([4, 4, 4], kind: other);
        expect((await app.state()).offers, hasLength(2));

        await answer(await app.forward(kind: kind));

        await expectOffered([(quietSender, other)]);
      });
    }

    test('to one sender leaves the misses of another alone', () async {
      await app.playAll([4, 4]);
      await app.play(1, sender: quietSecondSender);
      await app.play(4);
      await expectOffered(_offer);
    });

    test('forgives forwards delivered before it whose deadline passes '
        'later, though their outcome is recorded', () async {
      // Three delivery days, so that only the answer can forgive them.
      final early = [
        for (final days in [3, 2, 1])
          await app.forward(
            at: DateTime.now().subtract(Duration(days: days)),
          ),
      ];
      for (final item in early) {
        await seedOpening(
          app.db,
          userId: quietViewer,
          beaconId: item.beacon,
          at: DateTime.now(),
        );
      }
      await app.offerHelp(await app.forward());
      for (final item in early) {
        await app.pass(const Duration(hours: 1));
        await app.setDeadline(
          item.edge,
          DateTime.now().subtract(const Duration(minutes: 1)),
        );
        await app.sweep();
        expect(await app.outcome(item), outcomeOpenedSilent);
      }
      await expectOffered(const []);
      await app.passDays(1);

      await app.playAll([6, 6]);
      await expectOffered(const [], reason: 'two forwards since the answer');
      await app.play(6);
      await expectOffered(_offer);
    });

    test('does not forgive a removal made after it, whenever the forward '
        'arrived', () async {
      final early = [for (var i = 0; i < 3; i++) await app.forward()];
      await app.offerHelp(await app.forward());
      for (final item in early) {
        await app.remove(item);
      }
      await expectOffered(_offer);
    });

    test('given late to an item already counted replaces that miss', () async {
      final played = await app.playAll([4, 4]);
      await app.offerHelp(played.last);
      expect(await app.outcome(played.last), outcomeEngaged);
      await app.passDays(1);
      await app.playAll([4, 4]);
      await expectOffered(const []);

      await app.play(4);
      await expectOffered(_offer);
    });

    test('given late to a silence already counted withdraws the offer it led '
        'to', () async {
      final played = await app.playAll([6, 7, 6]);
      await expectOffered(_offer);
      await app.offerHelp(played.last);
      await expectOffered(const []);
    });
  });

  group('A forward delivered quietly', () {
    for (final step in [4, 5, 6, 7]) {
      test('that ends as $step is no miss and does not interrupt', () async {
        await app.play(4);
        final item = await app.play(step, quietly: true);
        await app.play(step, quietly: true);
        expect(await app.outcome(item), step);
        await app.play(4);
        await expectOffered(const []);

        await app.play(4);
        await expectOffered(_offer);
      });
    }

    test('still counts as answered when the viewer engages', () async {
      await app.playAll([4, 4]);
      await app.play(1, quietly: true);
      await app.playAll([4, 4]);
      await expectOffered(const []);
    });
  });

  group('Cancelling', () {
    test('an unread forward that was passed over withdraws the offer it led '
        'to', () async {
      final passed = await app.play(7);
      await app.playAll([4, 4]);
      await expectOffered(_offer);

      await app.cancel(passed);

      await expectOffered(const []);
      await app.play(4);
      await expectOffered(_offer);
    });
  });

  test('a forward of one item by two people counts for each of them', () async {
    for (var i = 0; i < 3; i++) {
      final item = await app.forward();
      await app.forward(beacon: item.beacon, sender: quietSecondSender);
      await app.remove(item);
    }
    await expectOffered(const [
      (quietSender, kindRequest),
      (quietSecondSender, kindRequest),
    ]);
  });
}
