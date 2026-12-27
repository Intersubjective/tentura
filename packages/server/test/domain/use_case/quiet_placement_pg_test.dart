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

const _kinds = {'Request': kindRequest, 'Post': kindPost};

/// Where a forwarded item stands for one viewer: in Quiet while every forward
/// of it that counts was delivered quietly, in normal Activity as soon as one
/// was not. Items are forwarded, cancelled and read through the production
/// GraphQL endpoint on a real Postgres; every reading is a fresh one.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_PLACEMENT_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_place',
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

  /// Forwards [item] by [sender], whom the viewer keeps quiet or not.
  Future<DeliveredEdge> deliver(
    String item, {
    required bool quiet,
    String sender = quietSender,
  }) async {
    if (quiet) await placement.keepQuiet(sender);
    final edge = await forwards.deliver(item, sender: sender);
    expect(edge.quiet, quiet, reason: 'how it was delivered');
    return edge;
  }

  Future<List<Object?>> jobRows() async => [
    for (final job in await forwards.jobs(quietViewer)) job.row,
  ];

  for (final MapEntry(key: name, value: kind) in _kinds.entries) {
    group('A $name', () {
      test('forwarded quietly is one receipt and one Quiet item, sends '
          'nothing and changes no counter', () async {
        final item = await forwards.item(kind: kind);
        final before = await placement.counters([item]);

        await deliver(item, quiet: true);

        expect(await forwards.receipts(quietViewer), hasLength(1));
        expect(await forwards.jobs(quietViewer), isEmpty);
        await placement.expectQuiet(item, kind: kind);
        expect(await placement.counters([item]), before);
      });

      test('forwarded quietly and then as usual by somebody else is one normal '
          'item, notified and counted for the usual forward alone', () async {
        final item = await forwards.item(kind: kind);
        await deliver(item, quiet: true);
        final before = await placement.counters([item]);

        await deliver(item, sender: quietSecondSender, quiet: false);

        await placement.expectNormal(item, kind: kind);
        final usual = await forwards.forwardReceipt(
          item,
          actor: quietSecondSender,
        );
        expect((await forwards.jobs(quietViewer)).single.receiptId, usual.id);
        final after = await placement.counters([item]);
        expect(after['unreadTotal'], (before['unreadTotal']! as int) + 1);
        expect(after['forYouDot'], isTrue);
        expect(
          after['events of $item'],
          kind == kindPost
              ? {'eventTotal': 1, 'unseenCount': 1}
              : {'eventTotal': 0, 'unseenCount': 0},
          reason: 'the quiet forward is no event of the row',
        );
      });

      test(
        'forwarded as usual and then quietly by somebody else stays the '
        'normal item it was, with its waiting job and its counters',
        () async {
          final item = await forwards.item(kind: kind);
          await deliver(item, sender: quietSecondSender, quiet: false);
          final waiting = await jobRows();
          expect(waiting, hasLength(1));
          final before = await placement.counters([item]);

          await deliver(item, quiet: true);

          await placement.expectNormal(item, kind: kind);
          expect(await jobRows(), waiting);
          expect(await placement.counters([item]), before);
        },
      );

      test('forwarded quietly by two people is one Quiet item of both, and '
          'neither notifies', () async {
        final item = await forwards.item(kind: kind);
        final before = await placement.counters([item]);
        await deliver(item, quiet: true);
        await deliver(item, sender: quietSecondSender, quiet: true);

        await placement.expectQuiet(
          item,
          kind: kind,
          from: [quietSender, quietSecondSender],
        );
        expect(await forwards.jobs(quietViewer), isEmpty);
        expect(await placement.counters([item]), before);
      });

      for (final usualFirst in [false, true]) {
        final order = usualFirst
            ? 'the usual one came first'
            : 'the quiet one came first';

        test('moves to Quiet when its only usual forward is cancelled '
            '($order), without sending anything', () async {
          final item = await forwards.item(kind: kind);
          final (:usual, quiet: _) = await _both(deliver, item, usualFirst);
          await placement.expectNormal(item, kind: kind);
          final sent = await forwards.sent();

          expect(
            await forwards.cancel(usual.id, sender: quietSecondSender),
            isTrue,
          );

          await placement.expectQuiet(item, kind: kind);
          expect((await placement.activity()).dot, isFalse);
          expect(await forwards.sent(), sent);
        });

        test('stays normal when its quiet forward is cancelled and the usual '
            'one remains ($order), without sending anything', () async {
          final item = await forwards.item(kind: kind);
          final (:quiet, usual: _) = await _both(deliver, item, usualFirst);
          await placement.expectNormal(item, kind: kind);
          final sent = await forwards.sent();

          expect(await forwards.cancel(quiet.id, sender: quietSender), isTrue);

          await placement.expectNormal(item, kind: kind);
          expect((await placement.activity()).dot, isTrue);
          expect(await forwards.sent(), sent);
        });
      }

      test('is attributed only to the quiet forwards that remain, and leaves '
          'Quiet with the last of them', () async {
        final item = await forwards.item(kind: kind);
        final first = await deliver(item, quiet: true);
        final second = await deliver(
          item,
          sender: quietSecondSender,
          quiet: true,
        );
        await placement.expectQuiet(
          item,
          from: [quietSender, quietSecondSender],
        );

        await forwards.cancel(first.id, sender: quietSender);
        await placement.expectQuiet(item, from: [quietSecondSender]);

        await forwards.cancel(second.id, sender: quietSecondSender);
        await placement.expectNotQuiet(item);
      });

      test('sent to several people at once is placed for each of them by '
          'their own setting', () async {
        final item = await forwards.item(kind: kind);
        await placement.keepQuiet();
        await forwards.deliver(item, to: [quietHelper, quietViewer]);

        await placement.expectQuiet(item, kind: kind);
        expect((await placement.activity()).dot, isFalse);
        await placement.expectNormal(item, kind: kind, viewer: quietHelper);
        expect((await placement.activity(quietHelper)).dot, isTrue);
      });

      test(
        'forwarded after «Show as usual» by the person who was quiet is a '
        'normal item, and the one that came quietly stays in Quiet',
        () async {
          final earlier = await forwards.item(kind: kind);
          final later = await forwards.item(kind: kind);
          await deliver(earlier, quiet: true);

          await app.quiet.showAsUsual(quietViewer, quietSender);
          await deliver(later, quiet: false);

          await placement.expectNormal(later, kind: kind);
          await placement.expectQuiet(earlier, kind: kind);
          expect((await placement.page()).total, 1);
          expect((await placement.activity()).dot, isTrue);
        },
      );

      test('forwarded again by the same person adds no item, receipt or '
          'count', () async {
        for (final quiet in [true, false]) {
          await app.reset();
          final item = await forwards.item(kind: kind);
          await deliver(item, quiet: quiet);
          final page = '${await placement.page()}';
          final rows = await placement.normalRows(item);
          final counters = await placement.counters([item]);
          final receipts = '${await forwards.receipts(quietViewer)}';

          final answer = await forwards.send(item);
          expect(answer['alreadyForwardedRecipientIds'], [quietViewer]);

          expect('${await placement.page()}', page, reason: 'quiet: $quiet');
          expect(await placement.normalRows(item), rows);
          expect(await placement.counters([item]), counters);
          expect('${await forwards.receipts(quietViewer)}', receipts);
        }
      });

      test('in Quiet to which something else happens gets a normal row with '
          'that event alone, and stays in Quiet when the event is '
          'dismissed', () async {
        final item = await forwards.item(kind: kind);
        await deliver(item, quiet: true);
        await deliver(item, sender: quietSecondSender, quiet: true);
        const from = [quietSender, quietSecondSender];
        final untouched = await placement.page();
        expect(untouched.beacons, [item]);

        final event = await placement.event(item, kind: kind);

        await placement.expectQuiet(
          item,
          from: from,
          normally: ['requestActivity'],
        );
        final activity = await placement.activity();
        final row = activity.events(item)!;
        expect(row['eventTotal'], 1);
        expect(row['eventUnseenCount'], 1);
        expect(ActivityReading.eventIds(row), [event]);
        expect(activity.dot, isTrue);
        expect('${await placement.page()}', '$untouched');

        await placement.clear(event);

        await placement.expectQuiet(item, from: from);
        expect((await placement.activity()).dot, isFalse);
        expect('${await placement.page()}', '$untouched');
      });

      test('keeps how each forward was delivered and its shared inbox item '
          'through every other forward and cancellation, until none '
          'remains', () async {
        const third = quietDecoySender;
        final item = await forwards.item(
          kind: kind,
          holders: [quietSender, quietSecondSender, third],
        );
        final stamps = <String, bool>{};
        Future<void> expectKept(String step) async {
          for (final MapEntry(key: edge, value: quiet) in stamps.entries) {
            expect(await forwards.stamp(edge), quiet, reason: step);
          }
          expect(await forwards.inbox(item), (0, false), reason: step);
        }

        final quiet = await deliver(item, quiet: true);
        stamps[quiet.id] = true;
        await expectKept('the quiet forward');
        await placement.expectQuiet(item);

        final usual = await deliver(
          item,
          sender: quietSecondSender,
          quiet: false,
        );
        stamps[usual.id] = false;
        await expectKept('a usual forward');
        await placement.expectNormal(item, kind: kind);

        final other = await deliver(item, sender: third, quiet: true);
        stamps[other.id] = true;
        await expectKept('another quiet forward');
        await placement.expectNormal(item, kind: kind);

        await forwards.cancel(usual.id, sender: quietSecondSender);
        await expectKept('the usual one cancelled');
        await placement.expectQuiet(item, from: [quietSender, third]);

        await forwards.cancel(quiet.id, sender: quietSender);
        await expectKept('a quiet one cancelled');
        await placement.expectQuiet(item, from: [third]);

        await forwards.cancel(other.id, sender: third);
        expect(await forwards.inbox(item), (3, true));
        await placement.expectNotQuiet(item);
      });
    });
  }

  test('Changing the setting afterwards moves no item that was already '
      'delivered', () async {
    for (final kind in _kinds.values) {
      await app.reset();
      final before = await forwards.item(kind: kind);
      final after = await forwards.item(kind: kind);
      await deliver(before, quiet: false);
      await deliver(after, quiet: true);
      await placement.expectNormal(before, kind: kind);

      await app.quiet.showAsUsual(quietViewer, quietSender);

      await placement.expectNormal(before, kind: kind);
      await placement.expectQuiet(after, kind: kind);
    }
  });
}

/// A usual forward by the second sender and a quiet one by the first.
Future<({DeliveredEdge quiet, DeliveredEdge usual})> _both(
  Future<DeliveredEdge> Function(
    String item, {
    required bool quiet,
    String sender,
  })
  deliver,
  String item,
  bool usualFirst,
) async {
  Future<DeliveredEdge> usual() =>
      deliver(item, sender: quietSecondSender, quiet: false);
  if (usualFirst) {
    final first = await usual();
    return (usual: first, quiet: await deliver(item, quiet: true));
  }
  final first = await deliver(item, quiet: true);
  return (quiet: first, usual: await usual());
}
