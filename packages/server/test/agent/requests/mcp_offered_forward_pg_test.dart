@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';

import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests('offered_forward', (fixture) {
  late ForwardShare share;
  late SavedForward offer;
  late RequestPgFixture sender;
  setUp(() async {
    share = await ForwardShare.create(fixture());
    offer = await SavedForward.save(share);
    await offer.link();
    sender = await controlGrant(
      fixture(),
      scopes: [readScope, ...requestScopes],
    );
  });

  Future<void> deliver(JsonObject args) async {
    expectApplied(await sender.call(confirmOffer, 'deliver', args));
    final edge = (await edgesFor(share)).single;
    expect(edge['sender_id'], grantOwner);
    expect(edge['recipient_id'], offer.user);
    expect(edge['note'], savedNote);
    expect(edge['cancelled_at'], isNull);
    final row = await offer.row();
    expect(row['state'], 'delivered');
    expect(row['forward_edge_id'], edge['id']);
    expect(await appPending(share), isEmpty);
    refused(
      await sender.call(confirmOffer, 'already-delivered', args),
      code: 'request_unavailable',
    );
    expect(await edgesFor(share), [edge]);
  }

  test(
    'the pending read supplies the two keys for delivering exactly one saved note',
    () async {
      final row = (await pendingItems(sender, share.id)).single;
      expect(row['state'], 'offered');
      expect(row['mergeId'], offer.merge);
      await deliver({
        'request_id': share.id,
        'pending_id': row['id'],
        'merge_id': row['mergeId'],
      });
    },
  );

  for (final scenario in [
    'wrong merge',
    'previous merge',
    'different Request',
    'different owner',
    'pending row',
    'closed Request',
  ]) {
    test('confirmation rejects a $scenario without a delivery', () async {
      final args = offer.confirmation;
      switch (scenario) {
        case 'wrong merge':
          final second = await SavedForward.save(share);
          await second.link();
          args['merge_id'] = second.merge;
        case 'previous merge':
          await fixture().expectMutationSuccess(
            share.authorJwt,
            'mutation { phantomUnmerge(phantomId: "${offer.phantom}", mergeId: "${offer.merge}") }',
            'phantomUnmerge',
          );
          await offer.link();
          expect(offer.merge, isNot(args['merge_id']));
        case 'different Request':
          args['request_id'] = (await ForwardShare.create(fixture())).id;
        case 'different owner':
          // Both senders have their own offered row on this Request. The
          // author cannot use the relay's valid pending/merge pair.
          final relay = await share.recipient();
          await share.forward(relay);
          final foreign = await SavedForward.save(share, owner: relay);
          await foreign.link();
          expect((await foreign.row())['sender_id'], relay);
          expect((await offer.row())['state'], 'offered');
          args.addAll(foreign.confirmation);
        case 'pending row':
          args['pending_id'] = (await SavedForward.save(share)).id;
        case 'closed Request':
          await getIt<ClosureCase>().close(
            authorId: grantOwner,
            beaconId: share.id,
          );
      }
      final before = await controlState(fixture());
      refused(
        await sender.call(confirmOffer, 'do-not-deliver', args),
        code: 'request_unavailable',
      );
      expect(await controlState(fixture()), before);
      expect((await offer.row())['state'], isNot('delivered'));
    });
  }

  Future<List<Object?>> prompts() async {
    final feed =
        await fixture().graphqlSuccess(share.authorJwt, '''
    {
      attentionFeed(view: "all", surface: "activity") {
        page { items { presentationKey targetEntityId } }
      }
    }''', 'attentionFeed')
            as JsonObject?;
    final page = feed!['page']! as JsonObject;
    return [
      for (final item in jsonRows(page['items']))
        if (item['presentationKey'] == 'request_forward_offered')
          item['targetEntityId'],
    ];
  }

  test(
    'Not now removes just one Activity prompt without notifying the recipient or losing the offer',
    () async {
      final other = await SavedForward.save(
        await ForwardShare.create(fixture()),
      );
      await other.link();
      final before = await prompts();
      expect(before, containsAll([offer.id, other.id]));
      final untouched = await other.row();
      Future<List<Object?>> attention() async => [
        for (final row in await fixture().oauth.query(
          '''
SELECT to_jsonb(o)::text FROM public.notification_outbox o WHERE account_id = @user
UNION ALL
SELECT to_jsonb(e)::text FROM public.attention_occurrence e
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = e.id
WHERE r.account_id = @user ORDER BY 1
''',
          {'user': offer.user},
        ))
          row.single,
      ];
      final original = await attention();
      expectApplied(
        await sender.call(dismissOffer, 'not-now', offer.dismissal),
      );
      expect(
        await prompts(),
        unorderedEquals(before.where((id) => id != offer.id)),
      );
      expect(await attention(), original);
      expect(await other.row(), untouched);
      expect(await edgesFor(share), isEmpty);
      expect((await offer.row())['state'], 'offered');
      expect((await appPending(share)).single['mergeId'], offer.merge);
      await deliver(offer.confirmation);
    },
  );
});
