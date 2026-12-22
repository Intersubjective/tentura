@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/presence_pg_fixture.dart';
import 'presence_watch_socket.dart';

Future<void> main() async {
  final pg = PresencePgFixture('presence_watch_count');
  final skip = await pgSkipReason(pg.target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  setUpAll(pg.start);

  test(
    'one and 200 mixed peers cost the same SQL statements and one presence read per snapshot',
    () async {
      final ids = List.generate(200, peerId);
      final author = peerId(201);
      await pg.people([...ids, author]);
      await pg.friends(ids.sublist(0, 70));
      await pg.chat(ids.sublist(70, 140), author: author);
      await pg.visible(ids.sublist(140));
      final socket = await watchFromPg(pg);
      pg.sql.reset();
      expect(await socket.watch([ids.first]), [
        (ids.first, 'online', storedSeen),
      ]);
      final single = pg.sql.count;
      expect(pg.sql.presenceReads, 1);
      pg.sql.reset();
      final indirect = await socket.watch([ids.last]);
      final indirectCount = pg.sql.count;
      final indirectReads = pg.sql.presenceReads;
      pg.sql.reset();
      final snapshot = await socket.watch(ids);
      expect(
        pg.sql.count,
        single,
        reason: 'SQL cost must not scale with the watch list',
      );
      expect(pg.sql.presenceReads, 1);
      expect(indirect, [(ids.last, 'online', storedSeen)]);
      expect(
        indirectCount,
        single,
        reason: 'a Field grant must cost the same as a friend grant',
      );
      expect(indirectReads, 1);
      expect(
        snapshot,
        unorderedEquals(ids.map((id) => (id, 'online', storedSeen))),
      );
    },
  );
}
