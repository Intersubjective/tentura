@Tags(['pg'])
@Timeout(Duration(minutes: 4))
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_function_calls.dart';
import '../../support/viewer_rows_fixture.dart';

/// An existing database must get the viewer-rows-first `post_my_posts` and
/// `person_bond_peers` through a migration, with unchanged signatures.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_VIEWER_ROWS_UPGRADE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_viewer_rows_upgrade',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('upgrading an existing database', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late List<List<Object?>> signaturesBefore;

    Future<List<List<Object?>>> signatures() async => [
      for (final row in await writer.execute('''
SELECT proname::text, pg_get_function_arguments(oid),
       pg_get_function_result(oid), provolatile::text
FROM pg_proc
WHERE pronamespace = 'public'::regnamespace
  AND proname IN ('post_my_posts', 'person_bond_peers')
ORDER BY proname
'''))
        row.toList(),
    ];

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: target,
        lastInclusiveVersion: '0417',
      );
      writer = session.writer;
      await seedViewerRowsUsers(writer);
      await seedViewerPosts(writer);
      await seedViewerSharedRequests(writer);
      signaturesBefore = await signatures();
      await migrateDbSchema(writer);
      await seedUnrelatedPosts(writer, idPrefix: 'Bvrowsone');
      await seedUnrelatedRequests(writer, idPrefix: 'Bvrowstwo');
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session);
    });

    test('keeps one function per read with the same signature', () async {
      expect(signaturesBefore, hasLength(2));
      expect(await signatures(), signaturesBefore);
    });

    test('My Posts returns the same rows and checks only those', () async {
      const sql = "SELECT id FROM public.post_my_posts('$vrViewer')";
      expect(
        (await writer.execute(sql)).map((r) => r.single),
        unorderedEquals([vrOwnPost, vrAdmittedPost]),
      );
      final calls = await pgFunctionCalls(writer, [
        'beacon_can_read_content',
      ], sql);
      expect(calls['beacon_can_read_content'], inInclusiveRange(1, 2));
    });

    test('bond peers returns the same rows and checks only those', () async {
      const sql = "SELECT peer_id FROM public.person_bond_peers('$vrViewer')";
      expect((await writer.execute(sql)).map((r) => r.single), [vrHelper]);
      final calls = await pgFunctionCalls(writer, ['block_hides'], sql);
      expect(calls['block_hides'], inInclusiveRange(1, 11));
    });
  });
}
