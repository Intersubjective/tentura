@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_window', (fixture) {
  test(
    'an event committed two seconds before check-in reaches the next window',
    () async {
      final f = await AttentionFixture.create(fixture());
      final id = await f.invite(f.writer);
      await Future<void>.delayed(const Duration(seconds: 2));
      Future<DateTime> cutoff() async =>
          (await f.writer.execute(
                "SELECT now() - interval '5 seconds'",
              )).single.single!
              as DateTime;
      final lowerBound = await cutoff();
      final first = await f.page();
      expect(upper(first).isBefore(lowerBound), isFalse);
      expect(upper(first).isAfter(await cutoff()), isFalse);
      expect(ids(first), isNot(contains(id)));
      await f.ack(first);
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      expect(ids(await f.page()), [id]);
    },
    tags: ['timing'],
  );

  test(
    'a late receipt dated two seconds before the captured upper is not lost',
    () async {
      final f = await AttentionFixture.create(fixture());
      // Deliberately inject a backdated receipt after capture. Production
      // writers use transaction time; the held-writer tests cover that path.
      final first = await f.page();
      final created = upper(first).subtract(const Duration(seconds: 2));
      final id = await f.invite(f.writer, createdAt: created);
      expect(ids(first), isNot(contains(id)));
      await f.ack(first);
      final next = await f.page();
      expect(ids(next), [id]);
      await f.ack(next);
      expect(ids(await f.page()), isEmpty);
    },
  );

  test(
    'one window pages oldest first and breaks timestamp ties by ID',
    () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();
      final first = await f.page(limit: 2);
      expect(ids(first), expected.take(2).toList());
      expect(
        cursor(first),
        isA<String>().having((s) => s, 'cursor', isNotEmpty),
      );
      final second = await f.page(limit: 2, after: first);
      expect(second['window_id'], first['window_id']);
      expect(upper(second), upper(first));
      expect(ids(second), [expected.last]);
      expect(cursor(second), isNull);
    },
  );

  test(
    'overlapping windows each show one copy and neither ack replays it',
    () async {
      final f = await AttentionFixture.create(fixture());
      final id = await f.invite(f.writer);
      await clearLag();
      final first = await f.page();
      final second = await f.page();
      expect(second['window_id'], isNot(first['window_id']));
      expect(ids(first), [id]);
      expect(ids(second), [id]);
      await f.ack(first);
      await f.ack(second);
      expect(ids(await f.page()), isEmpty);
    },
  );
});
