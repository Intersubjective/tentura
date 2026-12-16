@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../mcp/mcp_people_read_pg_fixture.dart'
    show PeopleReadPgFixture, readToolOutput;
import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_ack', (fixture) {
  test('acking an older window cannot rewind a newer checkpoint', () async {
    final f = await AttentionFixture.create(fixture());
    final older = await f.page();
    final newer = await f.page();
    expect(upper(newer).isAfter(upper(older)), isTrue);
    await f.ack(newer);
    expect(await f.checkpoint(), upper(newer));
    await f.ack(older);
    expect(await f.checkpoint(), upper(newer));
  });

  test(
    'an incomplete window refuses ack without advancing the checkpoint',
    () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();
      final first = await f.page(limit: 2);
      expect(ids(first), expected.take(2).toList());
      expect(cursor(first), isNotNull);
      final before = await f.checkpoint();
      await f.ack(first, incomplete: true);
      expect(await f.checkpoint(), before);
      expect(ids(await f.page()), expected);
    },
  );

  test(
    'acking all pages saves the exact upper and excludes every delivered ID',
    () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();
      final first = await f.page(limit: 2);
      final last = await f.page(limit: 2, after: first);
      expect([...ids(first), ...ids(last)], expected);
      await f.ack(last);
      expect(await f.checkpoint(), upper(first));
      expect(ids(await f.page()), isEmpty);
    },
  );

  test(
    'ack marks only listed receipts seen without moving discussion read state',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      await f.admit();
      final mention = await f.mention();
      final listed = await f.invite(f.writer);
      final other = await f.invite(f.writer);
      final room = {'user': f.owner, 'request': f.request};
      await f.api.oauth.query('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, last_seen_at)
VALUES (@user, @request, now() - interval '1 day')
ON CONFLICT DO NOTHING
''', room);
      Future<DateTime> seenThrough() async =>
          (await f.api.oauth.query('''
SELECT last_seen_at FROM public.beacon_room_seen
WHERE user_id = @user AND beacon_id = @request AND thread_item_id IS NULL
''', room)).single.single!
              as DateTime;
      Future<Map<String, bool>> seen() async => {
        for (final row in await f.api.oauth.query(
          '''
SELECT id, seen_at IS NOT NULL FROM public.notification_outbox
WHERE account_id = @user AND id IN (@mention, @listed, @other)
''',
          {
            'user': f.owner,
            'mention': mention,
            'listed': listed,
            'other': other,
          },
        ))
          row.first! as String: row.last! as bool,
      };
      final before = await seenThrough();
      expect(await seen(), {mention: false, listed: false, other: false});
      await clearLag();
      final page = await f.page();
      expect(ids(page), containsAll([mention, listed, other]));
      await f.ack(page, receipts: [mention, listed]);
      expect(await seen(), {mention: true, listed: true, other: false});
      expect(await seenThrough(), before);
    },
  );
  group('attention receipt acknowledgment', () {
    test(
      'marks both the caller’s inbox outcome and a listed receipt seen',
      () async {
        final f = await AttentionFixture.create(fixture());
        final changed = await _seedUnseenOutcome(f, f.owner);
        final listed = await f.invite(f.writer);
        expect(await _outcomeSeenAt(f, f.owner), isNull);
        expect(await _receiptSeenAt(f, listed), isNull);
        await clearLag();
        final page = await f.page();
        expect(cursor(page), isNull);
        expect(ids(page), contains(listed));

        final output = readToolOutput(
          await f.callAck(page, receipts: ['inbox:${f.request}', listed]),
        );

        expect(output['window_id'], page['window_id']);
        expect(await f.checkpoint(), upper(page));
        expect(
          await _outcomeSeenAt(f, f.owner),
          isA<DateTime>().having(
            (at) => at.isBefore(changed),
            'stale',
            isFalse,
          ),
        );
        expect(await _receiptSeenAt(f, listed), isNotNull);
      },
    );

    test('leaves another account’s inbox outcome unseen', () async {
      final f = await AttentionFixture.create(fixture());
      await _seedUnseenOutcome(f, f.peer);
      expect(await _outcomeSeenAt(f, f.peer), isNull);
      final page = await f.page();
      expect(cursor(page), isNull);

      final output = readToolOutput(
        await f.callAck(page, receipts: ['inbox:${f.request}']),
      );

      expect(output['window_id'], page['window_id']);
      expect(await f.checkpoint(), upper(page));
      expect(await _outcomeSeenAt(f, f.peer), isNull);
    });

    for (final (label, malformed) in [('empty', ''), ('non-string', 42)]) {
      test(
        'refuses a receipt ID that is $label without advancing the checkpoint',
        () async {
          final f = await AttentionFixture.create(fixture());
          final page = await f.page();
          expect(cursor(page), isNull);
          final before = await f.checkpoint();

          final response = await f.callAck(page, receipts: [malformed]);

          expect(await f.checkpoint(), before);
          expect(
            requireResult(response)['isError'],
            isTrue,
            reason: response.body,
          );
        },
      );
    }

    test('accepts every ID in changes and outstanding obligations', () async {
      final f = await AttentionFixture.create(fixture());
      final invitation = await f.invite(f.writer);
      final pendingHelper = await PeopleReadPgFixture(f.api).createUser('Jo');
      await f.offer();
      await f.offer(helper: pendingHelper);
      await f.admit();
      final mention = await f.mention();
      // Admitting Sam settles Sam's offer. Jo's pending offer is still owed a
      // response, so the page also has a live obligation to acknowledge.
      final obligation = await f.receipt(
        'requires_action AND settlement_kind IS NULL',
      );
      await clearLag();
      final page = await f.page();
      expect(cursor(page), isNull);
      expect(
        changes(page),
        containsAll([
          allOf(
            containsPair('id', invitation),
            containsPair('kind', 'inviteAccepted'),
          ),
          allOf(
            containsPair('id', mention),
            containsPair('kind', 'roomMention'),
          ),
          allOf(
            containsPair('kind', 'participantJoined'),
            containsPair('userId', f.peer),
          ),
        ]),
      );
      final outstanding = jsonRows(page['outstanding']);
      expect(outstanding, contains(containsPair('id', obligation)));

      await f.ack(
        page,
        receipts: {
          ...ids(page),
          for (final row in outstanding) row['id']! as String,
        }.toList(),
      );

      expect(await f.checkpoint(), upper(page));
    });
  });
});

Future<DateTime> _seedUnseenOutcome(AttentionFixture f, String user) async =>
    (await f.api.oauth.query(
          '''
INSERT INTO public.inbox_item (
  user_id, beacon_id, status, forward_count, latest_forward_at,
  outcome_changed_at, outcome_seen_at
) VALUES (@user, @request, 1, 1, now() - interval '1 hour', now(), NULL)
RETURNING outcome_changed_at
''',
          {'user': user, 'request': f.request},
        )).single.single!
        as DateTime;

Future<DateTime?> _outcomeSeenAt(AttentionFixture f, String user) async =>
    (await f.api.oauth.query(
          '''
SELECT outcome_seen_at FROM public.inbox_item
WHERE user_id = @user AND beacon_id = @request
''',
          {'user': user, 'request': f.request},
        )).single.single
        as DateTime?;

Future<DateTime?> _receiptSeenAt(AttentionFixture f, String id) async =>
    (await f.api.oauth.query(
          '''
SELECT seen_at FROM public.notification_outbox
WHERE account_id = @owner AND id = @id
''',
          {'owner': f.owner, 'id': id},
        )).single.single
        as DateTime?;
