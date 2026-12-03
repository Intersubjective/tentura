@Tags(['lock-gate', 'pg'])
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:test/test.dart';

const _tool = 'tool/lock_gate/lock_gate.dart';

void _expectFixtureCommand() {
  expect(
    File(_tool).existsSync(),
    isTrue,
    reason: 'The lock-gate tool must provide a disposable fixture command.',
  );
}

Future<Process> _startFixture([List<String> args = const []]) =>
    Process.start('timeout', [
      '--kill-after=5s',
      '90s',
      Platform.resolvedExecutable,
      _tool,
      'fixture',
      ...args,
    ]);

Future<Connection> _connect(String database) => Connection.open(
  Endpoint(
    host: Platform.environment['POSTGRES_HOST'] ?? '127.0.0.1',
    port: int.parse(Platform.environment['POSTGRES_PORT'] ?? '5432'),
    database: database,
    username: Platform.environment['POSTGRES_USERNAME'] ?? 'postgres',
    password: Platform.environment['POSTGRES_PASSWORD'] ?? 'password',
  ),
  settings: const ConnectionSettings(
    sslMode: SslMode.disable,
    connectTimeout: Duration(seconds: 5),
    queryTimeout: Duration(seconds: 10),
  ),
);

Future<Set<String>> _databases(Connection admin) async => {
  for (final row in await admin.execute('SELECT datname FROM pg_database'))
    row.single! as String,
};

// Keep the fixture open while a separate PostgreSQL session reads it. Closing
// stdin is the fixture command's normal request to tear down.
Future<void> _withFixture(
  Connection admin,
  Future<void> Function(String database) inspect,
) async {
  final before = await _databases(admin);
  final process = await _startFixture();
  final output = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final stderr = utf8.decoder.bind(process.stderr).join();
  try {
    if (!await output.moveNext()) {
      fail(
        'Expected a ready fixture database, got exit ${await process.exitCode}: ${await stderr}',
      );
    }
    final ready = jsonDecode(output.current) as Map<String, Object?>;
    final database = ready['database']! as String;
    expect(await _databases(admin), contains(database));
    expect(before, isNot(contains(database)), reason: 'Use a fresh database');
    await inspect(database);
    await process.stdin.close();
    while (await output.moveNext()) {
      // Drain any teardown output before waiting for the exit status.
    }
    expect(await process.exitCode, 0, reason: await stderr);
    expect(
      await _databases(admin),
      isNot(contains(database)),
      reason: 'Drop the fixture at teardown',
    );
  } finally {
    await process.stdin.close();
    await output.cancel();
    await process.exitCode;
  }
}

Future<Map<String, Object?>> _baseRowCounts(String database) async {
  final connection = await _connect(database);
  try {
    final counts = <String, Object?>{};
    for (final table in const [
      'user',
      'beacon',
      'invitation',
      'phantom',
      'phantom_pending_forward',
      'phantom_merge_job',
    ]) {
      final name = 'public."$table"';
      final present = await connection.execute(
        Sql.named('SELECT to_regclass(@name) IS NOT NULL'),
        parameters: {'name': name},
      );
      counts[table] = present.single.single! as bool
          ? (await connection.execute(
              'SELECT count(*) FROM $name',
            )).single.single
          : null;
    }
    return counts;
  } finally {
    await connection.close();
  }
}

Future<void> _expectDenseGraph(Connection fixture) async {
  final versions = await fixture.execute(
    'SELECT version FROM public.schema_version',
  );
  expect(
    versions.map((row) => row.single),
    unorderedEquals(migrationsForTesting.map((migration) => migration.version)),
  );

  final denseOwners = await fixture.execute('''
SELECT count(*) FROM (
  SELECT owner_id FROM public.phantom
  GROUP BY owner_id HAVING count(*) >= 10
) AS owners
''');
  expect(denseOwners.single.single, greaterThanOrEqualTo(3));

  final shared = await fixture.execute('''
WITH owners AS (SELECT DISTINCT owner_id FROM public.phantom),
visible_to_two AS (
  SELECT item.id, item.kind
  FROM public.beacon AS item
  CROSS JOIN owners
  CROSS JOIN LATERAL public.beacon_readable_ids(
    owners.owner_id, ARRAY[item.id]
  ) AS visible
  WHERE item.published_at IS NOT NULL
  GROUP BY item.id, item.kind
  HAVING count(DISTINCT owners.owner_id) >= 2
)
SELECT count(*) FILTER (WHERE kind = 0), count(*) FILTER (WHERE kind = 1)
FROM visible_to_two
''');
  expect(shared.single[0], greaterThan(0), reason: 'A shared Request');
  expect(shared.single[1], greaterThan(0), reason: 'A shared Post');

  // Live invitations are bearer links. The addressee labels identify which
  // owner intends to redeem each link while both invited_id values stay null.
  final invites = await fixture.execute(
    Sql.named('''
WITH owners AS (
  SELECT DISTINCT p.owner_id AS id, u.display_name
  FROM public.phantom p JOIN public."user" u ON u.id = p.owner_id
), live AS (
  SELECT user_id, addressee_name FROM public.invitation
  WHERE invited_id IS NULL AND accepted_at IS NULL
    AND (phantom_id IS NOT NULL OR created_at + make_interval(secs => @ttl::int) > now())
)
SELECT count(*)
FROM owners a JOIN owners b ON a.id < b.id AND a.display_name <> b.display_name
JOIN live ab ON ab.user_id = a.id AND ab.addressee_name = b.display_name
JOIN live ba ON ba.user_id = b.id AND ba.addressee_name = a.display_name
'''),
    parameters: {'ttl': kInvitationTTL.inSeconds},
  );
  expect(
    invites.single.single,
    greaterThan(0),
    reason: 'Two owners with live mutual invites',
  );

  // The pending row has no deadline column. On delivery contact_engage
  // resolves the inbound edge on this Request for the pending row's sender.
  final readyForEngagement = await fixture.execute('''
SELECT count(*)
FROM public.phantom_pending_forward AS pending
JOIN public.beacon_forward_edge AS parent
  ON parent.id = pending.parent_forward_edge_id
  AND parent.beacon_id = pending.beacon_id
  AND parent.recipient_id = pending.sender_id
WHERE pending.state = 'pending'
  AND parent.contact_deadline_at IS NOT NULL
  AND parent.cancelled_at IS NULL
  AND (parent.contact_resolved_at IS NULL OR parent.contact_outcome = 3)
''');
  expect(
    readyForEngagement.single.single,
    greaterThan(0),
    reason: 'A pending forward that can trigger contact engagement',
  );

  final queuedMerges = await fixture.execute('''
SELECT count(*)
FROM public.phantom_merge_job AS job
JOIN public.phantom AS person
  ON person.id = job.phantom_id AND person.owner_id = job.owner_id
WHERE job.state = 'queued'
''');
  // A leased/running job keeps state 'queued' in the current schema.
  expect(
    queuedMerges.single.single,
    greaterThan(0),
    reason: 'A queued or leased merge',
  );
}

void main() {
  test(
    'build a dense graph on a fully migrated disposable database and drop it',
    () async {
      _expectFixtureCommand();

      final adminDatabase =
          Platform.environment['POSTGRES_ADMIN_DBNAME'] ?? 'postgres';
      final protectedDatabases = {
        adminDatabase,
        Platform.environment['POSTGRES_DBNAME'] ?? 'postgres',
      };
      final before = {
        for (final database in protectedDatabases)
          database: await _baseRowCounts(database),
      };
      final admin = await _connect(adminDatabase);
      addTearDown(admin.close);
      late final String firstDatabase;
      await _withFixture(admin, (database) async {
        firstDatabase = database;
        final fixture = await _connect(database);
        try {
          expect(
            (await fixture.execute('SELECT current_database()')).single.single,
            database,
          );
          await _expectDenseGraph(fixture);
        } finally {
          await fixture.close();
        }
      });
      await _withFixture(admin, (database) async {
        expect(database, isNot(firstDatabase));
      });
      for (final database in protectedDatabases) {
        expect(
          await _baseRowCounts(database),
          before[database],
          reason: '$database receives no fixture rows',
        );
      }
    },
  );

  test('drop the newly migrated database when graph seeding fails', () async {
    _expectFixtureCommand();
    final admin = await _connect(
      Platform.environment['POSTGRES_ADMIN_DBNAME'] ?? 'postgres',
    );
    addTearDown(admin.close);
    final before = await _databases(admin);

    // At this checkpoint the builder reports the database it just migrated,
    // then waits for a line on stdin before starting the normal seed writes.
    final process = await _startFixture(['--pause-before=seed']);
    final output = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final stderr = utf8.decoder.bind(process.stderr).join();
    try {
      if (!await output.moveNext()) {
        fail(
          'Expected the pre-seed checkpoint. Exit ${await process.exitCode}: ${await stderr}',
        );
      }
      final checkpoint = jsonDecode(output.current) as Map<String, Object?>;
      final database = checkpoint['database']! as String;
      expect(database, matches(RegExp(r'^tentura_test_[a-z0-9_]+$')));
      expect(before, isNot(contains(database)));
      expect(await _databases(admin), contains(database));

      const fault = 'lock gate test rejected a phantom seed row';
      final fixture = await _connect(database);
      try {
        final versions = await fixture.execute(
          'SELECT version FROM public.schema_version',
        );
        expect(
          versions.map((row) => row.single),
          unorderedEquals(
            migrationsForTesting.map((migration) => migration.version),
          ),
        );
        await fixture.execute('''
CREATE FUNCTION public.lock_gate_test_reject_phantom() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  RAISE EXCEPTION '$fault';
END;
\$\$
''');
        await fixture.execute('''
CREATE TRIGGER lock_gate_test_reject_phantom
BEFORE INSERT ON public.phantom
FOR EACH ROW EXECUTE FUNCTION public.lock_gate_test_reject_phantom()
''');
      } finally {
        await fixture.close();
      }

      process.stdin.writeln('seed');
      await process.stdin.close();
      while (await output.moveNext()) {
        // Drain stdout while the CLI reports the failure and cleans up.
      }
      final code = await process.exitCode;
      final error = await stderr;
      expect(code, allOf(isNot(0), isNot(124), isNot(137)), reason: error);
      expect(
        error,
        contains(fault),
        reason: 'The real seed must hit the database trigger',
      );
      expect(
        await _databases(admin),
        isNot(contains(database)),
        reason: 'Drop the failed fixture database',
      );
    } finally {
      await process.stdin.close();
      await output.cancel();
      await process.exitCode;
    }
  });
}
