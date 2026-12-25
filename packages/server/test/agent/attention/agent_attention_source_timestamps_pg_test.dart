@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart';

import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import 'agent_attention_pg_fixture.dart';

// Exercise the app writers, not just column defaults: a client-supplied
// insert time would also break the open-transaction safety bound.
Future<DateTime> delayedWrite(String actor, Future<void> Function() write) {
  final db = getIt<TenturaDb>();
  return db.withMutatingUser(actor, () async {
    final row = await db
        .customSelect('SELECT now()::text AS started')
        .getSingle();
    await db.customStatement('SELECT pg_sleep(2)');
    await write();
    return DateTime.parse(row.read<String>('started')).toUtc();
  });
}

Future<void> expectDelivered(
  AttentionFixture f,
  Object? receipt,
  String kind,
) async {
  await clearLag();
  final events = changes(await f.page()).where((e) => e['kind'] == kind);
  expect(events.map((e) => e['id']), [receipt]);
}

Future<void> main() => McpPgFixture.register('attention_sources', (fixture) {
  test(
    'a pending offer and its obligation share the transaction start',
    () async {
      final f = await AttentionFixture.create(fixture());
      final start = await delayedWrite(f.peer, f.offer);
      final rows = await f.api.oauth.query(
        '''
SELECT offer.created_at, receipt.created_at
FROM public.beacon_help_offer offer
JOIN public.notification_outbox receipt ON receipt.beacon_id = offer.beacon_id
WHERE offer.beacon_id = @request AND offer.user_id = @peer
  AND receipt.account_id = @owner AND receipt.requires_action
''',
        {'request': f.request, 'peer': f.peer, 'owner': f.owner},
      );
      expect(rows.single, [start, start]);
    },
  );

  test(
    'admission, member join and receipt timestamps use transaction start',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      final start = await delayedWrite(f.owner, f.admit);
      final params = {'request': f.request, 'peer': f.peer};
      final created = <String, DateTime>{};
      for (final (table, predicate) in [
        ('beacon_participant', 'user_id = @peer'),
        ('beacon_help_offer_admission_event', 'offer_user_id = @peer'),
        (
          'beacon_activity_event',
          'target_user_id = @peer AND type = ${BeaconActivityEventTypeBits.participantJoined}',
        ),
        ('beacon_room_message', "system_payload->>'joinedUserId' = @peer"),
        (
          'notification_outbox',
          "account_id = @peer AND presentation_payload->>'eventType' = 'offerAccepted'",
        ),
      ]) {
        final source = await f.api.oauth.query('''
SELECT created_at FROM public.$table WHERE beacon_id = @request AND $predicate
''', params);
        expect(source, hasLength(1), reason: table);
        created[table] = source.single.single! as DateTime;
      }
      expect(created, {for (final table in created.keys) table: start});
    },
  );

  test(
    'a Field merge and its private link notice retain the merge transaction time',
    () async {
      final f = await AttentionFixture.create(fixture());
      final people = PeopleReadPgFixture(f.api);
      await people.voteFor(f.owner, f.peer);
      final phantom = await people.createPhantom(f.owner, 'Pat');
      final merges = getIt<PhantomMergeCase>();
      expect(
        await merges.link(ownerId: f.owner, phantomId: phantom, userId: f.peer),
        isTrue,
      );
      final proposal = (await merges.pendingLinkProposalIds(f.peer)).single;
      // The merge happens when the account answers «That's me». Its owner
      // transaction omits the answering account's identity.
      final start = await getIt<OwnerGraphTransactionPort>().run(
        {f.owner},
        '',
        (_) => delayedWrite('', () async {
          expect(
            await merges.answerLinkProposal(
              id: proposal,
              userId: f.peer,
              confirm: true,
            ),
            isTrue,
          );
        }),
      );
      final rows = await f.api.oauth.query(
        '''
SELECT m.created_at, o.occurred_at, r.created_at, r.id
FROM public.phantom_merge m
JOIN public.notification_outbox r ON r.account_id = m.owner_id
  AND r.target_entity_id = m.phantom_id AND r.presentation_key = 'person_link_merged'
JOIN public.attention_occurrence o ON o.id = r.occurrence_id
WHERE m.phantom_id = @phantom AND m.owner_id = @owner
''',
        {'phantom': phantom, 'owner': f.owner},
      );
      expect(rows.single.take(3), [start, start, start]);
      await expectDelivered(f, rows.single.last, 'phantomMerged');
    },
  );

  test(
    'an invitation acceptance and its receipt retain transaction time',
    () async {
      final f = await AttentionFixture.create(fixture());
      final start = await delayedWrite(f.peer, f.acceptInvite);
      final rows = await f.api.oauth.query(
        '''
SELECT o.occurred_at, r.created_at, r.id
FROM public.notification_outbox r
JOIN public.attention_occurrence o ON o.id = r.occurrence_id
WHERE r.account_id = @owner AND o.event_type = 'inviteAccepted'
''',
        {'owner': f.owner},
      );
      expect(rows.single.take(2), [start, start]);
      await expectDelivered(f, rows.single.last, 'inviteAccepted');
    },
  );

  test('final closure receipts retain the closing transaction time', () async {
    final f = await AttentionFixture.create(fixture(), asHelper: true);
    await f.offer();
    await f.admit();
    final start = await delayedWrite(
      f.owner,
      () => getIt<ClosureCase>().close(
        authorId: f.owner,
        beaconId: f.request,
      ),
    );
    final rows = await f.api.oauth.query(
      '''
SELECT created_at, id FROM public.notification_outbox
WHERE account_id = @peer AND beacon_id = @request
  AND presentation_payload->>'eventType' = 'closureFinalized'
''',
      {'peer': f.peer, 'request': f.request},
    );
    expect(rows.single.first, start);
    await expectDelivered(f, rows.single.last, 'closureFinalized');
  });

  test(
    'a mentioned message and its receipt retain the posting transaction time',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      await f.admit();
      final start = await delayedWrite(f.peer, f.postMention);
      final rows = await f.api.oauth.query(
        '''
SELECT m.created_at, o.occurred_at, r.created_at, r.id
FROM public.beacon_room_message m
JOIN public.notification_outbox r ON r.source_event_key = 'room_mention:' || m.id
JOIN public.attention_occurrence o ON o.id = r.occurrence_id
WHERE r.account_id = @owner AND m.beacon_id = @request AND r.kind = 'roomMention'
''',
        {'owner': f.owner, 'request': f.request},
      );
      expect(rows.single.take(3), [start, start, start]);
      await expectDelivered(f, rows.single.last, 'roomMention');
    },
  );
});
