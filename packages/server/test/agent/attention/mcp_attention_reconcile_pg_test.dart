@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_reconcile_fixture.dart';

Future<void> main() => registerGrantTests('activity_repair', (fixture) {
  test(
    'reconcile repairs only the caller’s missing obligation once and preserves private decisions',
    () async {
      final o = await AdmissionOffer.create(fixture());
      final v = await actor(fixture(), o.author);
      final room = await v.forwarded(status: 1);
      final closed = await v.forwarded(status: 3);
      await fixture().oauth.query(
        'UPDATE public.inbox_item SET tombstone_dismissed_at=now() WHERE beacon_id=@b',
        {'b': closed.id},
      );
      final id = await v.info(room.id, read: true, cleared: true);
      final old = await v.receipt(room.id, id);
      expect(old['seenAt'], isNotNull);
      expect(old['clearedAt'], isNotNull);
      Future<List<JsonObject>> inboxCards() async => [
        await v.inboxRow(room.id),
        await v.inboxRow(closed.id),
      ];
      final decisions = await inboxCards();
      expect(decisions.map((r) => r['status']), [
        'watching',
        'closedBeforeResponse',
      ]);
      expect(decisions.last['tombstoneDismissedAt'], isNotNull);
      final helper = await actor(fixture(), o.helper);
      final missing = await v.event(o.id, 'help_offer_submitted');
      await loseReceipt(fixture(), missing);
      expect(await v.outstanding(o.id), isNot(contains('helpOfferSubmitted')));
      Future<List<Object?>> receipts() async => [
        await v.allHistory(o.id),
        await helper.allHistory(o.id),
      ];
      final before = await receipts();
      invalidParams(
        await v.call(reconcile, {
          'operation_id': generateId('O'),
          'account_id': o.helper,
        }),
      );
      expect(await receipts(), before);
      final first = await v.apply(reconcile);
      expect(first['createdObligationCount'], 1);
      expect(await v.outstanding(o.id), contains('helpOfferSubmitted'));
      final next = await v.apply(reconcile);
      expect(next['createdObligationCount'], 0);
      expect(next['settledObligationCount'], 0);
      final app =
          (await v.mutate('attentionReconcile', '''
attentionReconcile {
      createdObligationCount settledObligationCount unrepairableObligationCount
      summary { unreadTotal needsYouTotal myDeskDot myDeskCount forYouDot forYouSweepEligible forYouReceiptSweepEligible }
    }'''))!
              as JsonObject;
      expect(first['summary'], app['summary']);
      expect(next['summary'], app['summary']);
      expect(await v.receipt(room.id, id), old);
      expect(await inboxCards(), decisions);
    },
  );
});
