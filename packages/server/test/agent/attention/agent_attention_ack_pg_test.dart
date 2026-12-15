@Tags(['pg'])
library;

import 'package:test/test.dart';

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
});
