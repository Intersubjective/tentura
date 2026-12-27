@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../support/quiet_placement_probe.dart';

/// Every count, dot and marker a forward has a part in, read before and after
/// the same forward delivered quietly and as usual. A quiet one moves none of
/// them; a usual one moves each exactly as it always did.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARD_COUNTERS_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_count',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietPlacement placement;
  late QuietDeliveries forwards;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target);
    placement = QuietPlacement(app);
    forwards = placement.forwards;
  });
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  /// What a usual forward of an item changes, by the name of the counter.
  final usually = <int, Counters Function(String item)>{
    kindRequest: (item) => {
      'unreadTotal': 1,
      'forYouDot': true,
      // An unanswered Request is decided, never swept.
      'forYouSweepEligible': false,
      'forYouReceiptSweepEligible': false,
      'history unread total': 1,
      'history unread rows': 1,
      'activity unread total': 1,
      'pinned total': 1,
      'markers': [item],
    },
    kindPost: (item) => {
      'unreadTotal': 1,
      'forYouDot': true,
      'forYouSweepEligible': true,
      'forYouReceiptSweepEligible': true,
      'history unread total': 1,
      'history unread rows': 1,
      'activity unread total': 1,
      'markers': [item],
      'events of $item': {'eventTotal': 1, 'unseenCount': 1},
    },
  };

  for (final (name, kind) in [('Request', kindRequest), ('Post', kindPost)]) {
    test('a $name forwarded quietly changes no counter, dot or marker and is '
        'still in History', () async {
      final item = await forwards.item(kind: kind);
      final before = await placement.counters([item]);
      expect(before['forYouDot'], isFalse);
      expect(before['unreadTotal'], 0);
      await placement.keepQuiet();

      await forwards.deliver(item);

      final after = await placement.counters([item]);
      for (final counter in before.keys) {
        expect(after[counter], before[counter], reason: counter);
      }
      final receipt = await forwards.forwardReceipt(item);
      expect(await placement.history(), [receipt.id]);
      await placement.expectQuiet(item, kind: kind);
    });

    test('a $name forwarded as usual changes every counter, dot and marker '
        'as it always did', () async {
      final item = await forwards.item(kind: kind);
      final before = await placement.counters([item]);

      await forwards.deliver(item);

      final after = await placement.counters([item]);
      expect(after, {...before, ...usually[kind]!(item)});
      final receipt = await forwards.forwardReceipt(item);
      expect(await placement.history(), [receipt.id]);
    });

    test('a quiet forward of a $name lights nothing when its sender takes it '
        'back, however the item reached the viewer besides', () async {
      for (final besides in [false, true]) {
        await app.reset();
        final item = await forwards.item(kind: kind);
        if (besides) await forwards.deliver(item, sender: quietSecondSender);
        final before = await placement.counters([item]);
        await placement.keepQuiet();
        final edge = await forwards.deliver(item);

        expect(await forwards.cancel(edge.id, sender: quietSender), isTrue);

        expect(await placement.counters([item]), before);
      }
    });

    test('a $name in Quiet leaves the counters another item lights as they '
        'are', () async {
      final usual = await forwards.item(kind: kind);
      final quiet = await forwards.item(kind: kind);
      await forwards.deliver(usual, sender: quietSecondSender);
      final before = await placement.counters([usual, quiet]);
      expect(before['markers'], [usual]);
      await placement.keepQuiet();

      await forwards.deliver(quiet);

      expect(await placement.counters([usual, quiet]), before);
      await placement.expectQuiet(quiet, kind: kind);
    });
  }

  test('a Request the viewer already helps with: a quiet forward changes '
      'nothing on My Work, a usual one lights it as it always did', () async {
    for (final quiet in [true, false]) {
      await app.reset();
      final item = await forwards.item();
      await app.forward(beacon: item, sender: quietDecoySender);
      await app.offerHelp((beacon: item, edge: '', kind: kindRequest));
      // The row saying «You offered help» lights My Work until dismissed.
      await app.app.data(
        quietViewer,
        'mutation { attentionDismissAll(operationId: "OPquietcount$quiet") '
        '{ status } }',
      );
      if (quiet) await placement.keepQuiet();
      final before = await placement.counters([item]);
      expect(before['myDeskDot'], isFalse);

      final edge = await forwards.deliver(item);
      expect(edge.quiet, quiet);

      final after = await placement.counters([item]);
      if (quiet) {
        // A row that says nothing is the same as no row.
        Object? unseen(Counters counters) => [
          for (final row in counters['my work']! as List)
            if ((row as Map)['unseenCount'] != 0) row,
        ];
        expect(unseen(before), isEmpty);
        expect(unseen(after), isEmpty);
        for (final counter in before.keys) {
          if (counter == 'my work') continue;
          expect(after[counter], before[counter], reason: counter);
        }
      } else {
        expect(after['myDeskDot'], isTrue);
        expect(after['myDeskCount'], before['myDeskCount']);
        expect(after['my work'], [
          {'beaconId': item, 'unseenCount': 1},
        ]);
        expect(after['forYouDot'], before['forYouDot']);
      }
    }
  });
}
