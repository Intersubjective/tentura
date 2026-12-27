@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../../../../client/test/support/activity_quiet_forwards_contract.dart';
import '../../../support/disposable_pg_target.dart';
import '../../../support/quiet_delivery_probe.dart';
import '../../../support/quiet_forwards_harness.dart';
import '../../../support/quiet_forwards_probe.dart';
import '../../../support/quiet_placement_probe.dart';

/// The Quiet read of the production GraphQL endpoint: what one item says, how
/// its pages hold together while the list changes, that quiet items take no
/// room in the normal pages, and that it only ever answers about the caller.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ACTIVITY_QUIET_GRAPHQL_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_read',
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

  /// Forwards new items of [kinds] one after another, quietly or as usual;
  /// returns them newest first.
  Future<List<String>> deliverAll(
    List<int> kinds, {
    required bool quiet,
  }) async {
    final sender = quiet ? quietSender : quietSecondSender;
    if (quiet) await placement.keepQuiet();
    final items = <String>[];
    for (final kind in kinds) {
      final item = await forwards.item(kind: kind);
      expect((await forwards.deliver(item, sender: sender)).quiet, quiet);
      items.insert(0, item);
    }
    return items;
  }

  Future<List<QuietPage>> walk({required int limit}) async {
    final pages = [await placement.page(limit: limit)];
    while (pages.last.next != null) {
      expect(pages.length, lessThan(20), reason: 'the walk must end');
      pages.add(await placement.page(limit: limit, cursor: pages.last.next));
    }
    return pages;
  }

  const mixed = [kindRequest, kindPost, kindRequest, kindPost, kindRequest];

  group('One Quiet item', () {
    test('names its kind, when it first came and everybody who forwarded it '
        'quietly, once each', () async {
      for (final kind in [kindRequest, kindPost]) {
        await app.reset();
        final item = await forwards.item(kind: kind);
        await placement.keepQuiet();
        final earliest = DateTime.now().subtract(const Duration(minutes: 1));
        await forwards.deliver(item);
        final alone = (await placement.page()).items.single;
        expect(alone.senders, [quietSender]);
        expect(alone.total, 1);
        expect(alone.at.isUtc, isTrue);
        expect(alone.at.isAfter(earliest), isTrue);
        expect(
          alone.at.isBefore(DateTime.now().add(const Duration(minutes: 1))),
          isTrue,
        );

        await placement.keepQuiet(quietSecondSender);
        await forwards.deliver(item, sender: quietSecondSender);
        // Again by the same person.
        await forwards.send(item, sender: quietSecondSender);

        final page = await placement.page();
        expect(page.total, 1);
        expect(page.next, isNull);
        final row = page.items.single;
        expect(row.beacon, item);
        expect(row.kind, kind);
        expect(row.senders, [quietSender, quietSecondSender]);
        expect(row.total, 2);
        expect(row.at, alone.at, reason: 'it does not move');
      }
    });

    test('names its senders as the viewer knows them', () async {
      await deliverAll([kindRequest], quiet: true);
      final body = await placement.answer(quietViewer);
      final page = (body['data'] as Map)[QuietPageWire.operation] as Map;
      final item = (page[QuietPageWire.items] as List).single as Map;
      // The harness names every person after their id.
      expect(item[QuietPageWire.senders], [
        {
          QuietPageWire.senderId: quietSender,
          QuietPageWire.senderName: quietSender,
        },
      ]);
    });

    test('counts every sender however many of them it lists', () async {
      const senders = [
        quietSender,
        quietSecondSender,
        quietDecoySender,
        quietHelper,
        quietStranger,
      ];
      final item = await forwards.item(holders: senders);
      for (final sender in senders) {
        await placement.keepQuiet(sender);
        await forwards.deliver(item, sender: sender);
      }
      final row = (await placement.page()).items.single;
      expect(row.total, senders.length);
      expect(row.senders, isNotEmpty);
      expect(row.senders.toSet(), hasLength(row.senders.length));
      expect(senders, containsAll(row.senders));
    });

    test('is absent while nothing is quiet', () async {
      await deliverAll([kindRequest, kindPost], quiet: false);
      final page = await placement.page();
      expect(page.items, isEmpty);
      expect(page.total, 0);
      expect(page.next, isNull);
    });
  });

  group('Quiet pages', () {
    test('of two hold five Requests and Posts as 2, 2 and 1, newest first, '
        'each once and all with the whole total', () async {
      final items = await deliverAll(mixed, quiet: true);

      final pages = await walk(limit: 2);

      expect(
        [for (final page in pages) page.beacons],
        [
          items.sublist(0, 2),
          items.sublist(2, 4),
          items.sublist(4),
        ],
      );
      expect([for (final page in pages) page.total], [5, 5, 5]);
      expect(
        [for (final page in pages) ...page.items.map((i) => i.kind)],
        mixed.reversed,
      );
      final times = [
        for (final page in pages) ...page.items.map((i) => i.at),
      ];
      expect(times, [...times]..sort((a, b) => b.compareTo(a)));
    });

    test('neither repeat nor drop an item when a new one arrives and an old '
        'one is forwarded by a second person after the first page', () async {
      final items = await deliverAll(mixed, quiet: true);
      final first = await placement.page(limit: 2);
      expect(first.beacons, items.sublist(0, 2));

      final [late] = await deliverAll([kindRequest], quiet: true);
      await placement.keepQuiet(quietSecondSender);
      // One already read, one yet to come.
      for (final item in [items.first, items.last]) {
        await forwards.deliver(item, sender: quietSecondSender);
      }

      final second = await placement.page(limit: 2, cursor: first.next);
      expect(second.beacons, items.sublist(2, 4));
      final third = await placement.page(limit: 2, cursor: second.next);
      expect(third.beacons, items.sublist(4));
      expect(third.next, isNull);
      expect(third.items.single.total, 2);

      final fresh = await placement.page(limit: 100);
      expect(fresh.beacons, [late, ...items]);
      expect(fresh.total, 6);
    });

    test('hold every item once when all of them came at the same '
        'moment', () async {
      final items = await deliverAll(mixed, quiet: true);
      const same = "'2026-12-01T10:00:00.123456Z'";
      await app.db.runTx((tx) async {
        // Wherever the server takes the first arrival from.
        await tx.execute('SET LOCAL session_replication_role = replica');
        for (final (table, column) in [
          ('beacon_forward_edge', 'created_at'),
          ('inbox_item', 'latest_forward_at'),
          ('attention_request_state', 'first_entry_at'),
          ('notification_outbox', 'created_at'),
        ]) {
          await tx.execute('UPDATE public.$table SET $column = $same');
        }
      });

      final read = [
        for (final page in await walk(limit: 2)) ...page.beacons,
      ];
      expect(read, unorderedEquals(items));
      final again = [
        for (final page in await walk(limit: 1)) ...page.beacons,
      ];
      expect(again, read, reason: 'the order is stable');
    });

    test('hold twenty items unless asked otherwise', () async {
      await placement.keepQuiet();
      for (var i = 0; i < 21; i++) {
        await forwards.deliver(await forwards.item());
      }
      final page = await placement.page();
      expect(page.items, hasLength(20));
      expect(page.total, 21);
      expect(
        (await placement.page(cursor: page.next)).items,
        hasLength(1),
      );
    });

    test('are not read from a cursor the server did not issue', () async {
      await deliverAll([kindRequest], quiet: true);
      final body = await placement.answer(quietViewer, cursor: 'nonsense');
      expect(body['errors'], isNotEmpty);
    });
  });

  group('Newer quiet items take no room among', () {
    test('the unanswered Requests, by page or by name', () async {
      final normal = await deliverAll([kindRequest, kindRequest], quiet: false);
      final quiet = await deliverAll(
        [kindRequest, kindRequest, kindRequest],
        quiet: true,
      );
      const offers = r'''
query($limit: Int, $id: String) {
  activityOffers(limit: $limit, beaconId: $id) {
    totalCount nextCursor items { beaconId } } }
''';

      expect(
        (await app.app.data(quietViewer, offers, {
          'limit': 2,
        }))['activityOffers'],
        {
          'totalCount': 2,
          'nextCursor': null,
          'items': [
            for (final item in normal) {'beaconId': item},
          ],
        },
      );
      for (final item in quiet) {
        final one = await app.app.data(quietViewer, offers, {'id': item});
        expect((one['activityOffers'] as Map)['items'], isEmpty);
      }
      expect((await placement.page()).beacons, quiet);
    });

    test('the Posts of the Activity stream', () async {
      final normal = await deliverAll([kindPost, kindPost], quiet: false);
      final quiet = await deliverAll(
        [kindPost, kindPost, kindPost],
        quiet: true,
      );

      final feed = await app.app.data(quietViewer, '''
{ attentionFeed(view: "all", surface: "activity", limit: 2) {
    page { nextCursor items { itemKind beaconId } } } }
''');

      expect((feed['attentionFeed'] as Map)['page'], {
        'nextCursor': null,
        'items': [
          for (final item in normal)
            {'itemKind': 'requestActivity', 'beaconId': item},
        ],
      });
      expect((await placement.page()).beacons, quiet);
    });
  });

  group('The Quiet read', () {
    test('takes a cursor and a limit and nobody to read about', () async {
      expect(await placement.arguments(), {
        QuietPageWire.cursor,
        QuietPageWire.limit,
      });
    });

    test('is refused without signing in', () async {
      final items = await deliverAll([kindRequest], quiet: true);
      final body = await placement.answer(null);
      expect(body['errors'], isNotEmpty);
      expect('$body', isNot(contains(items.single)));
    });

    test("tells nobody but the viewer about the viewer's items", () async {
      final items = await deliverAll([kindRequest, kindPost], quiet: true);
      for (final other in [quietSender, quietAuthor, quietStranger]) {
        final page = await placement.page(viewer: other);
        expect(page.items, isEmpty, reason: other);
        expect(page.total, 0, reason: other);
      }
      expect((await placement.page()).beacons, items);
    });
  });
}
