@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_reconcile_fixture.dart';

Future<void> main() => registerGrantTests('activity_captures', (fixture) {
  for (final (status, taken) in [
    ('complete', 0),
    ('partial', 1),
    ('stale', 2),
  ]) {
    test(
      'Request capture is read-only and applies just its remaining members: $status',
      () async {
        final offer = await AdmissionOffer.create(fixture());
        final v = await actor(fixture(), offer.author);
        final live = await v.event(offer.id, 'help_offer_submitted');
        final ids = await v.infos(offer.id, count: 2);
        final before = await v.allHistory(offer.id);
        final token = await v.capture(offer.id);
        expect(token['snapshotToken'], isNotEmpty);
        expect(token['receiptIds'], unorderedEquals(ids));
        expect(await v.allHistory(offer.id), before);
        final late = await v.info(offer.id);
        for (final id in ids.take(taken)) {
          expect(
            (await v.appClear(
              await v.appCapture(offer.id, only: id),
            ))['appliedReceiptIds'],
            [id],
          );
        }
        final result = await v.apply(clear, clearArgs(token));
        expect(result['status'], status);
        expect(result['appliedReceiptIds'], unorderedEquals(ids.skip(taken)));
        expect(result['skippedReceiptIds'], unorderedEquals(ids.take(taken)));
        for (final row in await v.appHistoryFor(offer.id)) {
          expect(
            row['clearedAt'],
            ids.contains(row['id']) ? isNotNull : isNull,
          );
        }
        for (final id in [late, live]) {
          expect(
            await v.receipt(offer.id, id),
            containsPair('clearedAt', null),
          );
        }
      },
    );
  }
  test(
    'single receipt token is account-bound even for another room member',
    () async {
      final room = await FactRoom.create(fixture());
      final v = await actor(fixture(), room.author);
      final member = await actor(fixture(), await room.invite());
      await member.info(room.id);
      final ids = await v.infos(room.id, count: 2);
      Future<List<Object?>> receipts() async => [
        await v.allHistory(room.id),
        await member.allHistory(room.id),
      ];
      final before = await receipts();
      // Named here so that the inventory can cite this suite for the tool.
      final token = await v.read('tentura_attention_clear_snapshot', {
        'receipt_id': ids.first,
        'kind': 'explicit',
      });
      expect(token['receiptIds'], [ids.first]);
      expect(await receipts(), before);
      final denied = await member.apply(clear, clearArgs(token));
      expect(denied, containsPair('status', 'denied'));
      expect(denied['appliedReceiptIds'], isEmpty);
      expect(await receipts(), before);
      final result = await v.apply(clear, clearArgs(token));
      expect(result['status'], 'complete');
      expect(result['appliedReceiptIds'], [ids.first]);
      expect((await v.receipt(room.id, ids.last))['clearedAt'], isNull);
    },
  );
});
