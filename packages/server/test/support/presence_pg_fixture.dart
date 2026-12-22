import 'package:drift_postgres/drift_postgres.dart';
import 'package:get_it/get_it.dart';
import 'package:postgres/postgres.dart' show Connection, Sql;
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/user_presence_repository.dart';
import 'package:tentura_server/env.dart';

import 'disposable_pg_target.dart';
import 'query_counter.dart';

final storedSeen = DateTime.utc(2026, 12, 1, 13, 14, 15, 123);
const viewer = 'Ua00000000001';
String peerId(int n) => 'Ub${n.toRadixString(16).padLeft(11, '0')}';

/// The writer seeds fixtures directly; only application calls through Drift
/// contribute to the statement budget.
final class PresencePgFixture {
  PresencePgFixture(String name)
    : target = DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_${name.toUpperCase()}_PG_TEST_DB',
        defaultNamePrefix: 'tentura_test_$name',
      );

  final DisposablePgTarget target;
  late final DisposablePgWriterSession session;
  Connection get writer => session.writer;
  final sql = PresenceStatements();
  late final TenturaDb db;
  late final repository = UserPresenceRepository(db);

  Future<void> start() async {
    session = await setUpDisposablePgWriter(target: target);
    GetIt.I.registerSingleton<Env>(Env.test());
    db = TenturaDb.forTest(
      database: PgDatabase.opened(
        writer,
        enableMigrations: false,
      ).interceptWith(sql),
    );
    addTearDown(() async {
      await GetIt.I.unregister<Env>();
      await tearDownDisposablePgWriter(session: session, drift: db);
    });
  }

  Future<void> people(List<String> ids) async {
    await writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    final params = {
      'ids': [viewer, ...ids],
    };
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, id, 'key-' || id FROM unnest(@ids::text[]) AS id
'''),
      parameters: params,
    );
    await writer.execute(
      Sql.named('''
INSERT INTO public.user_presence (user_id, status, last_seen_at, last_notified_at)
SELECT id, 1, @seen, 'epoch' FROM unnest(@ids::text[]) AS id
ON CONFLICT (user_id) DO UPDATE SET status = 1, last_seen_at = EXCLUDED.last_seen_at
'''),
      parameters: {...params, 'seen': storedSeen},
    );
  }

  Future<void> friends(List<String> ids) => writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
SELECT '$viewer', id, 1 FROM unnest(@ids::text[]) AS id
UNION ALL SELECT id, '$viewer', 1 FROM unnest(@ids::text[]) AS id
'''),
    parameters: {'ids': ids},
  );

  /// Admitted participants of a closed Request retain chat access without
  /// qualifying for the active-Request Field bond.
  Future<void> chat(List<String> peers, {required String author}) async {
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('Bpresencechat', '$author', 'Chat', '', 1, now())
''');
    await writer.execute(
      Sql.named('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
SELECT 'Bpresencechat', id, 2, 0, 3 FROM unnest(@ids::text[]) AS id
'''),
      parameters: {
        'ids': [viewer, ...peers],
      },
    );
  }

  /// Seed the published graph result at the current trust generation, after
  /// edge/block writes, without making calls to the shared MeritRank service.
  Future<void> visible(List<String> ids) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.person_visible_set_cache (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES ('$viewer', '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id), @ids::text[])
ON CONFLICT (viewer_id, ctx) DO UPDATE SET mr_epoch = EXCLUDED.mr_epoch,
  trust_gen = EXCLUDED.trust_gen, peer_ids = EXCLUDED.peer_ids
'''),
      parameters: {'ids': ids},
    );
    final row = await writer.execute(
      "SELECT public.person_visible_peer_ids_tx('$viewer', '')",
    );
    expect(row.single.single, unorderedEquals(ids));
  }
}

final class PresenceStatements extends QueryCounter {
  int presenceReads = 0;

  @override
  void reset() {
    super.reset();
    presenceReads = 0;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (RegExp(
      r'\buser_presence\b',
      caseSensitive: false,
    ).hasMatch(statement)) {
      presenceReads++;
    }
    return super.runSelect(executor, statement, args);
  }
}
