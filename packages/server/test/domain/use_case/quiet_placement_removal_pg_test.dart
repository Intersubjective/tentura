@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_removal_harness.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../support/quiet_placement_probe.dart';

/// Taking a forward out of Activity takes it out of wherever it stood, Quiet
/// or normal, and Undo returns it to where it belongs now. What else happened
/// to the item is not the forward's and stays as it is.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_PLACEMENT_REMOVAL_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_remv',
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

  final ways = <String, Future<String> Function(Forwarded item)>{
    'Remove from Activity': (item) => app.remove(item),
    '«Not for me»': (item) => app.notForMe(item),
    'a removal turned into «Not for me»': (item) async {
      final decision = await app.remove(item);
      await app.upgrade(decision);
      return decision;
    },
  };

  for (final (name, kind) in [('Request', kindRequest), ('Post', kindPost)]) {
    /// A forwarded item, in Quiet or not.
    Future<Forwarded> placed({required bool quiet}) async {
      final item = await forwards.item(kind: kind);
      if (quiet) await placement.keepQuiet();
      final edge = await forwards.deliver(item);
      expect(edge.quiet, quiet);
      return (beacon: item, edge: edge.id, kind: kind);
    }

    Future<void> expectPlaced(
      Forwarded item, {
      required bool quiet,
      bool event = false,
    }) => quiet
        ? placement.expectQuiet(
            item.beacon,
            kind: kind,
            normally: [if (event) 'requestActivity'],
          )
        : placement.expectNormal(item.beacon, kind: kind);

    /// The sender's own operation refuses a Request the recipient has put
    /// aside; its forward may still end in other ways, a block for one.
    Future<void> cancelled(String edge, {required String by}) async {
      if (kind == kindRequest) return app.app.cancelForward(edge);
      expect(await forwards.cancel(edge, sender: by), isTrue);
    }

    for (final quiet in [true, false]) {
      group('A $name ${quiet ? 'in Quiet' : 'in normal Activity'}', () {
        for (final MapEntry(key: way, value: decide) in ways.entries) {
          test('is in neither after $way, and where it was after '
              'Undo', () async {
            final item = await placed(quiet: quiet);
            await expectPlaced(item, quiet: quiet);
            final page = '${await placement.page()}';
            final before = (await placement.activity()).placement;

            final decision = await decide(item);

            await placement.expectGone(item.beacon);
            expect((await placement.page()).total, 0);
            expect((await placement.activity()).dot, isFalse);

            await app.undo(decision);

            await expectPlaced(item, quiet: quiet);
            expect('${await placement.page()}', page);
            expect((await placement.activity()).placement, before);
          });

          test('to which something else happened keeps that event in normal '
              'Activity through $way and its Undo', () async {
            final item = await placed(quiet: quiet);
            final event = await placement.event(item.beacon, kind: kind);
            await expectPlaced(item, quiet: quiet, event: true);

            final decision = await decide(item);

            await placement.expectGone(
              item.beacon,
              normally: ['requestActivity'],
            );
            final activity = await placement.activity();
            final row = activity.events(item.beacon)!;
            expect(row['eventTotal'], 1);
            expect(ActivityReading.eventIds(row), [event]);
            expect(activity.dot, isTrue);

            await app.undo(decision);
            await expectPlaced(item, quiet: quiet, event: true);
          });
        }

        test('comes back without the event the viewer had dismissed, before '
            'the removal or after it', () async {
          for (final dismissedFirst in [true, false]) {
            await app.reset();
            final item = await placed(quiet: quiet);
            final event = await placement.event(item.beacon, kind: kind);
            if (dismissedFirst) await placement.clear(event);
            final decision = await app.remove(item);
            if (!dismissedFirst) await placement.clear(event);
            await placement.expectGone(item.beacon);

            await app.undo(decision);

            await expectPlaced(item, quiet: quiet);
            final activity = await placement.activity();
            final row =
                activity.pin(item.beacon) ?? activity.events(item.beacon);
            expect(
              ActivityReading.eventIds(row),
              isNot(contains(event)),
              reason: 'dismissed before the removal: $dismissedFirst',
            );
          }
        });
      });
    }

    test('A $name whose only usual forward is cancelled between the removal '
        'and its Undo comes back to Quiet', () async {
      final item = await placed(quiet: true);
      final usual = await forwards.deliver(
        item.beacon,
        sender: quietSecondSender,
      );
      await placement.expectNormal(item.beacon, kind: kind);
      final decision = await app.remove(item);
      await placement.expectGone(item.beacon);

      await cancelled(usual.id, by: quietSecondSender);
      await placement.expectGone(item.beacon);
      await app.undo(decision);

      await placement.expectQuiet(item.beacon, kind: kind);
      expect((await placement.activity()).dot, isFalse);
    });

    test('A $name whose quiet forward is cancelled between the removal and '
        'its Undo comes back to normal Activity', () async {
      final item = await placed(quiet: true);
      await forwards.deliver(item.beacon, sender: quietSecondSender);
      final decision = await app.remove(item);

      await cancelled(item.edge, by: quietSender);
      await app.undo(decision);

      await placement.expectNormal(item.beacon, kind: kind);
    });
  }
}
