@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_reconcile_fixture.dart';

Future<void> main() => registerGrantTests('activity_settlement', (fixture) {
  for (final plan in [false, true]) {
    test(
      plan
          ? 'a due step requires its own action, not manual settlement'
          : 'only dismissing the card is allowed and leaves the pending offer private',
      () async {
        final room = plan ? await PlanRoom.create(fixture()) : null;
        final o = room?.offer ?? await AdmissionOffer.create(fixture());
        final v = await actor(fixture(), room?.helper ?? o.author);
        final id = await v.event(
          o.id,
          plan ? 'plan_step_due' : 'help_offer_submitted',
        );
        final kind = plan ? 'planStepDue' : 'helpOfferSubmitted';
        final before = await v.receipt(o.id, id);
        expect(before, containsPair('settlementKind', null));
        expect(await v.outstanding(o.id), contains(kind));
        final helper = await actor(fixture(), o.helper);
        final helperRows = await helper.allHistory(o.id);
        for (final reason in ['resolved', 'cancelled', if (plan) 'dismissed']) {
          await v.refused(settle, {'receipt_id': id, 'kind': reason});
          expect(await v.receipt(o.id, id), before);
          expect(await v.outstanding(o.id), contains(kind));
        }
        if (!plan) {
          expect(
            (await v.apply(settle, {
              'receipt_id': id,
              'kind': 'dismissed',
            }))['changed'],
            1,
          );
          expect((await v.receipt(o.id, id))['settlementKind'], 'dismissed');
          expect(await v.outstanding(o.id), isNot(contains(kind)));
          await o.expectPending(backup: false);
          expect(await helper.allHistory(o.id), helperRows);
        }
      },
    );
  }
});
