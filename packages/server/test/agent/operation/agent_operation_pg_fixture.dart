import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import 'agent_operation_test_support.dart';

const _tool = 'phantoms_create_batch';
const _operationId = 'import-address-book';
const defaultOperationArgs = '{"count":3}';

final class OperationPgFixture {
  OperationPgFixture(
    this.target,
    this.writer, {
    this._openDriver,
  });

  final DisposablePgTarget target;
  final Connection writer;
  final OpenOperationDriver? _openDriver;
  late String userId;
  late String grantId;
  var _userSequence = 0;

  Future<Result> query(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) => writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> seed() async {
    if ((await _operationTables()).length == 2) {
      await query(
        'TRUNCATE public.agent_operation_effect, public.agent_operation',
      );
    }
    userId = generateId('U');
    await query(
      '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@user, 'Agent fixture owner', @publicKey)
''',
      {
        'user': userId,
        'publicKey': pgTestPublicKey(
          'o${_userSequence ~/ 9}',
          _userSequence % 9 + 1,
        ),
      },
    );
    _userSequence++;
    await query('''
INSERT INTO public.agent_client (id, kind, verified)
VALUES ('https://agent.example.test/operation-client', 'cimd', true)
ON CONFLICT (id) DO NOTHING
''');
    final grant = await query(
      '''
INSERT INTO public.agent_grant
  (user_id, client_id, resource, scopes, policy, label, terms_version)
SELECT @user, 'https://agent.example.test/operation-client', uri, ARRAY['people.write'],
       '{"confirm_mode":"all_outward","admission_mode":"known_only","daily_outward_budget":37}'::jsonb,
       'Agent fixture', '2026-12'
FROM public.oauth_resource WHERE uri LIKE '%/mcp'
RETURNING id::text
''',
      {'user': userId},
    );
    grantId = grant.single.single! as String;
  }

  Future<Result> _operationTables() => query('''
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'public'
  AND table_type = 'BASE TABLE'
  AND table_name IN ('agent_operation', 'agent_operation_effect')
''');

  Future<OperationWorker> openWorker() async {
    expect(
      (await _operationTables()).map((row) => row.single),
      unorderedEquals(['agent_operation', 'agent_operation_effect']),
      reason: 'The writer requires durable operation and effect storage',
    );
    final openDriver = _openDriver;
    if (openDriver == null) {
      fail('Bind the production operation API to the test driver.');
    }
    final db = openDisposablePgDatabase(target);
    final driver = await openDriver(db, (
      userId: userId,
      grantId: grantId,
      tool: _tool,
      operationId: _operationId,
    ));
    final worker = OperationWorker._(db, driver, this);
    addTearDown(worker.close);
    return worker;
  }

  Future<
    ({
      String state,
      String hash,
      int fence,
      double? leaseUntil,
      Map<String, Object?>? result,
    })
  >
  operation() async {
    final rows = await query(
      '''
SELECT state::text, args_hash::text, fence,
       extract(epoch FROM lease_until)::double precision, result::text
FROM public.agent_operation
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @operationId
''',
      {'grant': grantId, 'tool': _tool, 'operationId': _operationId},
    );
    expect(
      rows,
      hasLength(1),
      reason: 'One durable row per grant, tool and ID',
    );
    final row = rows.single;
    return (
      state: row[0]! as String,
      hash: row[1]! as String,
      fence: row[2]! as int,
      leaseUntil: row[3] as double?,
      result: row[4] == null
          ? null
          : jsonDecode(row[4]! as String) as Map<String, Object?>,
    );
  }

  Future<List<OperationEffect>> effects() async => [
    for (final row in await query('''
SELECT entity_kind::text, entity_id::text, outcome::text
FROM public.agent_operation_effect
'''))
      (
        entityKind: row[0]! as String,
        entityId: row[1]! as String,
        outcome: row[2]! as String,
      ),
  ];

  Future<List<String>> phantoms() async => [
    for (final row in await query(
      'SELECT id FROM public.phantom WHERE owner_id = @owner',
      {'owner': userId},
    ))
      row.single! as String,
  ];

  Future<double> databaseClock() async =>
      (await query('''
SELECT extract(epoch FROM clock_timestamp())::double precision
''')).single.single!
          as double;

  Future<String> markWalStart() async {
    // The test cluster leaves track_commit_timestamp off. Read the actual
    // commit record from WAL in this disposable database instead.
    await query('CREATE EXTENSION IF NOT EXISTS pg_walinspect');
    final rows = await query('SELECT pg_current_wal_insert_lsn()::text');
    return rows.single.single! as String;
  }

  Future<double> chunkCommitTimestamp(String startLsn) async {
    final rows = await query(
      '''
SELECT extract(epoch FROM split_part(description, ';', 1)::timestamptz)::double precision
FROM public.pg_get_wal_records_info(@start::pg_lsn, pg_current_wal_flush_lsn())
WHERE resource_manager = 'Transaction' AND record_type = 'COMMIT'
  AND xid = (SELECT xmin FROM public.agent_operation_effect)
''',
      {'start': startLsn},
    );
    expect(rows, hasLength(1), reason: 'Observe the chunk transaction commit');
    return rows.single.single! as double;
  }

  Future<void> setLeaseRemaining(int seconds) async {
    final result = await query(
      '''
UPDATE public.agent_operation
SET lease_until = clock_timestamp() + make_interval(secs => @seconds::double precision)
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @operationId
''',
      {
        'grant': grantId,
        'tool': _tool,
        'operationId': _operationId,
        'seconds': seconds,
      },
    );
    expect(result.affectedRows, 1, reason: 'Advance the simulated lease clock');
  }
}

final class OperationWorker {
  OperationWorker._(this.db, this._writer, this.fixture);

  final TenturaDb db;
  final OperationDriver _writer;
  final OperationPgFixture fixture;
  Future<void>? _closed;

  Future<void> close() => _closed ??= db.close();

  Future<OperationClaim> claim({String jsonArgs = defaultOperationArgs}) =>
      _writer.claim(jsonDecode(jsonArgs) as Map<String, Object?>);

  Future<void> commit(
    int fence,
    int chunkIndex,
    Future<List<OperationEffect>> Function() mutate, {
    Future<void> Function()? settleBudget,
  }) => _writer.commit(
    fence: fence,
    chunkIndex: chunkIndex,
    mutate: mutate,
    settleBudget: settleBudget ?? _noBudget,
  );

  Future<void> complete(int fence, Map<String, Object?> result) =>
      _writer.complete(fence, result);

  Future<OperationEffect> createPhantom({
    String displayName = 'Operation test phantom',
  }) async {
    final id = generateId('PH');
    // Use this worker's database so the insertion joins the transaction under
    // test. Observe committed rows through the separate fixture connection.
    await db.customStatement(
      r'''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES ($1, $2, $3)
''',
      [id, fixture.userId, displayName],
    );
    return (entityKind: 'phantom', entityId: id, outcome: 'created');
  }

  // Make WAL readable as soon as the chunk commits on asynchronous clusters.
  Future<void> flushChunkWalAtCommit() =>
      db.customStatement('SET LOCAL synchronous_commit = on');

  static Future<void> _noBudget() async {}
}
