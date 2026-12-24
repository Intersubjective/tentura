@Tags(['pg'])
@Timeout(Duration(minutes: 4))
library;

import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart' show Connection;
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_function_calls.dart';
import '../../support/viewer_rows_fixture.dart';

// Field Posts, My Posts and bond peers are reads about one viewer. The
// authorization checks they run must follow the viewer's own rows, not the
// number of Posts and Requests in the database. Work is measured in function
// calls, never in time.

const _fieldPostFunctions = ['field_item_visible', 'beacon_can_read_content'];

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_VIEWER_ROWS_COST_TEST_DB',
    defaultNamePrefix: 'tentura_test_viewer_rows_cost',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late TenturaDb database;
  late _StatementCapture capture;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    capture = _StatementCapture();
    database = TenturaDb(target.databaseEnv, scopeInterceptor: () => capture);
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: database);
  });

  setUp(() async {
    await writer.execute('TRUNCATE public.beacon, public."user" CASCADE');
    await seedViewerRowsUsers(writer);
  });

  group("Field Posts check visibility only for the viewer's Posts", () {
    test('unrelated Posts add no visibility calls', () async {
      await seedViewerPosts(writer);
      await seedUnrelatedPosts(writer, idPrefix: 'Bvrowsone');
      capture.statements.clear();

      final snapshot = await ConstellationFieldRepository(database, _Profiles())
          .readSnapshot(
            viewerId: vrViewer,
            context: '',
            params: (
              filters: ConstellationFieldMembershipFilters.defaults,
              projection: ConstellationProjection.full,
            ),
          );
      expect(
        snapshot.posts.map((p) => p.id),
        unorderedEquals([vrOwnPost, vrAdmittedPost]),
      );
      // The Posts statement exactly as production issued it.
      final posts = capture.statements.singleWhere(
        (s) => s.sql.contains('root_excerpt'),
      );
      Future<Map<String, int>> calls() => pgFunctionCalls(
        writer,
        _fieldPostFunctions,
        posts.sql,
        parameters: posts.arguments,
      );

      final first = await calls();
      expect(first['field_item_visible'], inInclusiveRange(1, 2));
      expect(first['beacon_can_read_content'], inInclusiveRange(1, 2));

      await seedUnrelatedPosts(writer, idPrefix: 'Bvrowstwo');
      expect(await calls(), first);
    });
  });

  group("My Posts checks readability only for the viewer's Posts", () {
    Future<Map<String, int>> calls() => pgFunctionCalls(
      writer,
      ['beacon_can_read_content'],
      "SELECT * FROM public.post_my_posts('$vrViewer')",
    );

    test('unrelated Posts add no visibility calls', () async {
      await seedViewerPosts(writer);
      await seedUnrelatedPosts(writer, idPrefix: 'Bvrowsone');
      final rows = await writer.execute(
        "SELECT id FROM public.post_my_posts('$vrViewer')",
      );
      expect(
        rows.map((r) => r.single),
        unorderedEquals([vrOwnPost, vrAdmittedPost]),
      );

      final first = await calls();
      expect(first['beacon_can_read_content'], inInclusiveRange(1, 2));

      await seedUnrelatedPosts(writer, idPrefix: 'Bvrowstwo');
      expect(await calls(), first);
    });
  });

  group("bond peers check blocks only for the viewer's co-members", () {
    const peersSql =
        "SELECT peer_id FROM public.person_bond_peers('$vrViewer')";

    Future<List<Object?>> peers() async => [
      for (final row in await writer.execute(peersSql)) row.single,
    ];

    Future<int> blockCalls() async => (await pgFunctionCalls(writer, [
      'block_hides',
    ], peersSql))['block_hides']!;

    test('unrelated Requests add no block checks', () async {
      await seedViewerSharedRequests(writer);
      await seedUnrelatedRequests(writer, idPrefix: 'Bvrowsone');
      expect(await peers(), [vrHelper]);
      final first = await blockCalls();
      expect(first, greaterThan(0));

      await seedUnrelatedRequests(writer, idPrefix: 'Bvrowstwo');
      expect(await blockCalls(), first);
      expect(await peers(), [vrHelper]);
    });

    test(
      'a peer sharing ten Requests is checked once, not once per Request',
      () async {
        await seedViewerSharedRequests(writer);
        await seedUnrelatedRequests(writer, idPrefix: 'Bvrowsone');

        expect(await peers(), [vrHelper]);
        // Ten from the membership view's author check, one for the peer.
        expect(await blockCalls(), inInclusiveRange(1, 11));
      },
    );
  });
}

typedef _Statement = ({String sql, List<Object?> arguments});

/// Records every SELECT the repository sends, so it can be replayed as issued.
final class _StatementCapture extends QueryInterceptor {
  final statements = <_Statement>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((sql: statement, arguments: List.of(args)));
    return executor.runSelect(statement, args);
  }
}

final class _Profiles extends Fake implements UserProfileBatchLookup {
  @override
  Future<Map<String, ConstellationPeerRecord>> constellationProfilesByIds(
    Iterable<String> ids,
  ) async => {
    for (final id in ids) id: ConstellationPeerRecord(id: id, displayName: id),
  };
}
