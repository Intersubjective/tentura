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

enum PresenceGrant {
  friendship('mutual friendship'),
  field('indirect Field visibility'),
  bond('active Request bond'),
  forward('temporary forward'),
  room('shared room membership');

  const PresenceGrant(this.label);
  final String label;
}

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

  Future<void> restoreOnline(String id) => writer.execute(
    Sql.named('''
UPDATE public.user_presence SET status = 1, last_seen_at = @seen WHERE user_id = @id
'''),
    parameters: {'id': id, 'seen': storedSeen},
  );

  Future<void> friends(
    List<String> ids, {
    String viewerId = viewer,
  }) => writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
SELECT @viewer, id, 1 FROM unnest(@ids::text[]) AS id
UNION ALL SELECT id, @viewer, 1 FROM unnest(@ids::text[]) AS id
'''),
    parameters: {'ids': ids, 'viewer': viewerId},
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

  Future<void> _request(String id, String owner) => writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$id', '$owner', 'Request', '', 0, 0, false, now())
''');

  Future<void> bond(String id, String owner, List<String> viewers) async {
    await _request(id, owner);
    // The author has no participant row, so no room grant overlaps the bond.
    await writer.execute(
      Sql.named('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
SELECT @id, uid, 2, 0, 3 FROM unnest(@ids::text[]) AS uid
'''),
      parameters: {'id': id, 'ids': viewers},
    );
  }

  Future<void> forward(
    String id,
    String owner, {
    List<String> recipients = const [viewer],
  }) async {
    await _request(id, owner);
    await writer.execute(
      Sql.named('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
SELECT @id, @owner, uid FROM unnest(@ids::text[]) AS uid
'''),
      parameters: {'id': id, 'owner': owner, 'ids': recipients},
    );
  }

  Future<void> closeRequest(String id) => writer.execute(
    "UPDATE public.beacon SET status = 6 WHERE id = '$id'",
  );

  Future<void> leaveRoom(String id) => writer.execute('''
UPDATE public.beacon_participant SET room_access = 5
WHERE beacon_id = 'Bpresencechat' AND user_id = '$id'
''');

  /// Each viewer gets the same single grant, whether measuring one or 50.
  Future<void> grant(
    PresenceGrant grant,
    String peer, {
    required String roomAuthor,
    List<String> others = const [],
  }) async {
    final viewers = [viewer, ...others];
    switch (grant) {
      case PresenceGrant.friendship:
        await friends(viewers, viewerId: peer);
      case PresenceGrant.field:
        break;
      case PresenceGrant.bond:
        await bond('Bpresencebond', peer, viewers);
      case PresenceGrant.forward:
        await forward('Bpresencefrwd', peer, recipients: viewers);
      case PresenceGrant.room:
        await chat([peer, ...others], author: roomAuthor);
    }
    for (final id in viewers) {
      await visible([if (grant == PresenceGrant.field) peer], viewerId: id);
    }
  }

  Future<void> revoke(
    PresenceGrant grant,
    String peer, {
    List<String> others = const [],
  }) async {
    switch (grant) {
      case PresenceGrant.friendship:
        await writer.execute(
          Sql.named('''
DELETE FROM public.vote_user WHERE (subject = @peer AND object = ANY(@ids::text[]))
                               OR (object = @peer AND subject = ANY(@ids::text[]))
'''),
          parameters: {
            'peer': peer,
            'ids': [viewer, ...others],
          },
        );
        for (final id in [viewer, ...others]) {
          await visible([], viewerId: id);
        }
      case PresenceGrant.field:
        for (final id in [viewer, ...others]) {
          await visible([], viewerId: id);
        }
      case PresenceGrant.bond:
        await closeRequest('Bpresencebond');
      case PresenceGrant.forward:
        await writer.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = 'Bpresencefrwd'
''');
      case PresenceGrant.room:
        await leaveRoom(peer);
    }
  }

  /// Seed the published graph result at the current trust generation, after
  /// edge/block writes, without making calls to the shared MeritRank service.
  Future<void> visible(List<String> ids, {String viewerId = viewer}) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.person_visible_set_cache (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (@viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id), @ids::text[])
ON CONFLICT (viewer_id, ctx) DO UPDATE SET mr_epoch = EXCLUDED.mr_epoch,
  trust_gen = EXCLUDED.trust_gen, peer_ids = EXCLUDED.peer_ids
'''),
      parameters: {'ids': ids, 'viewer': viewerId},
    );
    final row = await writer.execute(
      Sql.named("SELECT public.person_visible_peer_ids_tx(@viewer, '')"),
      parameters: {'viewer': viewerId},
    );
    expect(row.single.single, unorderedEquals(ids));
  }
}

final class PresenceStatements extends QueryCounter {
  int presenceReads = 0;

  /// Pause delivery of one result after Postgres has released the connection.
  Future<void> Function()? afterNextSelect;

  /// Ignore access lookups and hold the stored status itself.
  Future<void> Function()? afterNextPresenceRead;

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
  ) async {
    var pause = afterNextSelect;
    afterNextSelect = null;
    if (RegExp(
      r'\buser_presence\b',
      caseSensitive: false,
    ).hasMatch(statement)) {
      presenceReads++;
      pause ??= afterNextPresenceRead;
      afterNextPresenceRead = null;
    }
    final rows = await super.runSelect(executor, statement, args);
    if (pause != null) await pause();
    return rows;
  }
}
