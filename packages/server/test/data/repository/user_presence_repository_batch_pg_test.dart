@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/enums.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/presence_batch.dart';
import '../../support/presence_pg_fixture.dart';

Future<void> main() async {
  final pg = PresencePgFixture('presence_batch');
  final skip = await pgSkipReason(pg.target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  setUpAll(pg.start);

  test(
    'batch presence returns only stored rows in one statement, preserving statuses and timestamps',
    () async {
      final a = peerId(1);
      final b = peerId(2);
      final c = peerId(3);
      await pg.people([a, b, c]);
      final earlier = storedSeen.subtract(const Duration(hours: 1));
      await pg.writer.execute(
        "UPDATE public.user_presence SET status = 2, last_seen_at = '${earlier.toIso8601String()}' WHERE user_id = '$b'",
      );
      await pg.writer.execute(
        "DELETE FROM public.user_presence WHERE user_id = '$c'",
      );
      pg.sql.reset();
      final read = presenceBatch(pg.repository);
      final result = await read([a, b, c]);
      expect(pg.sql.presenceReads, 1);
      expect(pg.sql.count, 1);
      expect(result.keys, unorderedEquals([a, b]));
      expect(result[a]!.userId, a);
      expect(result[a]!.status, UserPresenceStatus.online);
      expect(result[a]!.lastSeenAt.toUtc(), storedSeen);
      expect(result[b]!.userId, b);
      expect(result[b]!.status, UserPresenceStatus.offline);
      expect(result[b]!.lastSeenAt.toUtc(), earlier);
    },
  );

  test('an empty presence batch returns no rows without issuing SQL', () async {
    pg.sql.reset();
    final read = presenceBatch(pg.repository);
    expect(await read([]), isEmpty);
    expect(pg.sql.count, 0);
  });
}
