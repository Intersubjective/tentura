@Tags(['pg'])
library;

import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/dashboard_friend_participation_repository.dart';
import 'package:tentura_server/domain/request_context.dart';

import '../../support/field_events_pg_fixture.dart';
import '../../support/query_counter.dart';

class _Capture extends QueryCounter {
  late String query;
  late List<Object?> params;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    query = statement;
    params = args;
    return super.runSelect(executor, statement, args);
  }
}

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('friendbudget')) return;
  Future<void> sql(String text) => f.db.execute(text);
  setUpAll(() async {
    await sql('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, id, rpad(id,44,'x') FROM (
  SELECT 'Uwide' || lpad(i::text, 8, '0') AS id FROM generate_series(0,999) i
) u
''');
    await sql(r'''
CREATE OR REPLACE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE sql STABLE AS $$
  SELECT id FROM public."user" WHERE id LIKE 'Uwide%'
$$
''');
    await sql('DELETE FROM public.person_visible_set_cache');
  });
  for (final (label, size, width) in [
    ('single', 1, 1),
    ('quiet', 400, 1),
    ('dense', 400, 10),
  ]) {
    test('$label: one read and one batch of distinct candidates', () async {
      await sql('''
INSERT INTO public.beacon (id,user_id,title,description,status,is_discoverable,published_at)
SELECT 'Bwide'||lpad(i::text,8,'0'), '$fieldAuthor','Request','Help',0,false,now()
FROM generate_series(0,${size - 1}) i
''');
      await sql('''
INSERT INTO public.beacon_pinned (user_id, beacon_id)
SELECT '$fieldViewer', id FROM public.beacon
''');
      await sql('''
INSERT INTO public.beacon_forward_edge (beacon_id,sender_id,recipient_id)
SELECT id,'$fieldAuthor','$fieldViewer' FROM public.beacon WHERE right(id,1) IN ('0','4','8')
''');
      await sql('''
INSERT INTO public.beacon_participant (beacon_id,user_id,room_access,role,created_at)
SELECT 'Bwide'||lpad(i::text,8,'0'), 'Uwide'||lpad(((i*13+j)%1000)::text,8,'0'),3,2,
       '2026-01-01'::timestamptz+i*interval '1 minute'
FROM generate_series(0,${size - 1}) i CROSS JOIN generate_series(0,${width - 1}) j
WHERE ${label == 'quiet' ? 'i % 19 = 0' : 'true'}
''');
      for (final table in [
        'beacon',
        'beacon_forward_edge',
        'beacon_pinned',
        'beacon_participant',
        '"user"',
      ]) {
        await sql('ANALYZE public.$table');
      }
      final capture = _Capture();
      final db = TenturaDb.scoped(
        getIt<MainDbPool>(),
        scopeInterceptor: () => capture,
      );
      addTearDown(db.close);
      final repo = DashboardFriendParticipationRepository(db);
      final context = RequestContext(requestId: 'budget')..actor = fieldViewer;
      final rows = await context.run(
        () => db.withConnectionScope(() => repo.readFriends(limit: 3)),
      );
      expect(capture.count, 1);
      expect(rows, hasLength(size == 1 ? 1 : 3));
      expect(rows.first.representative.beaconId, switch (label) {
        'single' => 'Bwide00000000',
        'quiet' => 'Bwide00000380',
        _ => 'Bwide00000398',
      });
      final query = capture.query;
      expect('beacon_readable_ids'.allMatches(query), hasLength(1));
      expect(query, isNot(contains('beacon_can_read')));
      final statement = 'EXPLAIN (ANALYZE, BUFFERS) $query';
      Future<String> explain() async => (await f.db.execute(
        statement,
        parameters: capture.params,
      )).map((r) => r.first).join('\n');
      // Cold visibility, not cold OS buffers: clear only the disposable DB.
      await sql('DELETE FROM public.person_visible_set_cache');
      final plan = await explain();
      expect(
        plan,
        isNot(
          matches(
            RegExp(
              'beacon_room_message|reaction|beacon_activity_event|activity_feed',
            ),
          ),
        ),
      );
      if (Platform.environment['DASHBOARD_PLAN'] == '1') {
        final samples = <double>[];
        double ms(String p) => double.parse(
          RegExp(r'Execution Time: ([0-9.]+)').firstMatch(p)!.group(1)!,
        );
        for (var i = 0; i < 20; i++) {
          samples.add(ms(await explain()));
        }
        samples.sort();
        stdout.writeln(
          '$label ${rows.length} cold=${ms(plan)} p95=${samples[18]} samples=$samples\n$plan',
        );
      }
      final distinct = label == 'quiet' ? 22 : size;
      expect(
        plan,
        matches(RegExp('CTE Scan on candidates .*rows=$distinct loops=1')),
      );
      expect(plan, matches(RegExp(r'CTE readable\s+->  ProjectSet .*loops=1')));
    });
  }
}
