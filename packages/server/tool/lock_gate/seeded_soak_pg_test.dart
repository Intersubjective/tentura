@Tags(['lock-gate', 'pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:test/test.dart';

import 'collision_fixture.dart';
import 'matrix_cli_test_support.dart';

typedef _Report = Map<String, Object?>;

const _seed = 781;
const _smokeDuration = Duration(minutes: 5);
const _checks = [
  'at most one merge per phantom',
  'no job stuck past its lease',
  'no lost tag membership',
  'no lost pin',
  'trust rows match votes',
  'privacy suite',
];

_Report _object(Object? value) => value! as _Report;

List<_Report> _actions(_Report report) =>
    (report['actions']! as List<Object?>).map(_object).toList();

List<(String, String, String)> _choices(_Report report) {
  final actions = _actions(report);
  expect(actions, isNotEmpty);
  return actions.map((entry) {
    final (action, actor, target) = (
      entry['action']! as String,
      entry['actor']! as String,
      entry['target']! as String,
    );
    expect([action, actor, target], everyElement(isNotEmpty));
    return (action, actor, target);
  }).toList();
}

// Use the lock-gate inspection protocol: read the live database name, make
// any observations or install probes, then release the runner with "run".
Future<void> _withSoak(
  List<String> options,
  Future<void> Function(
    Connection db,
    Future<_Report> Function({Future<void> Function()? during}) resume,
  )
  inspect, {
  String limit = '45s',
  bool fails = false,
  Future<void> Function(Connection)? beforeChecks,
}) async {
  final process = await startLockGate(
    [
      'soak',
      ...options,
      '--pause-before=run',
      if (beforeChecks != null) '--pause-before=checks',
    ],
    limit: limit,
  );
  final output = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final stderr = utf8.decoder.bind(process.stderr).join();

  Future<_Report> nextObject(String expected) async {
    if (!await output.moveNext()) {
      final code = await process.exitCode;
      fail('Expected $expected from soak. Exit $code.\n${await stderr}');
    }
    return _object(jsonDecode(output.current));
  }

  try {
    final ready = await nextObject('a ready collision fixture');
    final database = ready['database']! as String;
    final db = await Connection.open(
      CollisionFixtureStore.endpoint(database),
      settings: const ConnectionSettings(
        sslMode: SslMode.disable,
        connectTimeout: Duration(seconds: 5),
        queryTimeout: Duration(seconds: 10),
      ),
    );
    try {
      await inspect(db, ({during}) async {
        process.stdin.writeln('run');
        await process.stdin.flush();
        await during?.call();
        if (beforeChecks != null) {
          final checkpoint = await nextObject('the post-action checkpoint');
          expect(checkpoint['phase'], 'checks');
          await beforeChecks(db);
          process.stdin.writeln('checks');
          await process.stdin.flush();
        }
        return nextObject('a measurement report');
      });
    } finally {
      await db.close();
    }
    await process.stdin.close();
    expect(await output.moveNext(), isFalse, reason: 'One report per soak');
    final code = await process.exitCode;
    expect(
      code,
      fails ? allOf(isPositive, isNot(anyOf(64, 124, 137))) : 0,
      reason: await stderr,
    );
  } finally {
    await process.stdin.close();
    await output.cancel();
    await process.exitCode;
    await stderr;
  }
}

Future<Object?> _scalar(Connection db, String sql) async =>
    (await db.execute(sql)).single.single;

Future<int> _deadlocks(Connection db) async =>
    (await _scalar(db, '''
SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()
'''))!
        as int;

Future<void> _recordFixture(Connection db) async {
  final versions = await db.execute(
    'SELECT version FROM public.schema_version',
  );
  expect(
    versions.map((row) => row.single),
    unorderedEquals(migrationsForTesting.map((migration) => migration.version)),
  );
  await db.execute('''
CREATE TEMP TABLE soak_fixture_phantoms AS
SELECT id, owner_id FROM public.phantom
''');
  await db.execute('''
CREATE TEMP TABLE soak_fixture_owners AS
SELECT DISTINCT owner_id FROM soak_fixture_phantoms
''');
  await db.execute('''
CREATE TEMP TABLE soak_original_anchor_ops AS
SELECT viewer_id, client_op_id FROM public.constellation_anchor_op_log
''');
}

Future<void> _installTagWriteProbe(Connection db) async {
  await db.execute('CREATE SEQUENCE public.soak_tag_attempts');
  await db.execute('CREATE SEQUENCE public.soak_failed_tag');
  await db.execute('''
CREATE TABLE public.soak_tag_settings (
  owner_id text NOT NULL,
  phantom_id text NOT NULL,
  operation_key bigint NOT NULL,
  deadlock_timeout text NOT NULL,
  log_lock_waits text NOT NULL,
  owner_scope_enforce text NOT NULL
)
''');
  await db.execute(r'''
CREATE FUNCTION public.soak_probe_tag() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  operation_key bigint := greatest(1, hashtextextended(
    json_build_array(NEW.owner_id, NEW.tag_id, NEW.phantom_id, NEW.source)::text, 0
  ) & 9223372036854775807);
BEGIN
  IF TG_WHEN = 'BEFORE' THEN
    IF nextval('public.soak_tag_attempts') = 1 THEN
      PERFORM setval('public.soak_failed_tag', operation_key);
      RAISE EXCEPTION 'soak test serialization conflict' USING ERRCODE = '40001';
    END IF;
  ELSE
    INSERT INTO public.soak_tag_settings VALUES (
      NEW.owner_id, NEW.phantom_id, operation_key,
      current_setting('deadlock_timeout'),
      current_setting('log_lock_waits'),
      current_setting('tentura.owner_scope_enforce')
    );
  END IF;
  RETURN NEW;
END;
$$
''');
  await db.execute('''
CREATE TRIGGER soak_retry_first_tag
BEFORE INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.soak_probe_tag()
''');
  await db.execute('''
CREATE TRIGGER soak_observe_committed_tag
AFTER INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.soak_probe_tag()
''');
}

Future<void> _installTagFailure(Connection db, String fault) async {
  await db.execute('''
CREATE FUNCTION public.soak_fail_tag() RETURNS trigger LANGUAGE plpgsql AS \$\$
BEGIN
  $fault
  RETURN NEW;
END;
\$\$
''');
  await db.execute('''
CREATE TRIGGER soak_fail_tag
BEFORE INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.soak_fail_tag()
''');
}

void _expectFailedTagActions(
  _Report report, {
  required String sqlstate,
  required int retries,
}) {
  final tags = _actions(
    report,
  ).where((action) => action['action'] == 'tag ops');
  expect(tags, isNotEmpty);
  for (final tag in tags) {
    expect(tag['outcome'], 'error');
    expect(tag['sqlstate'], sqlstate);
    expect(tag['retries'], retries);
  }
  final invariants = _object(report['invariants']);
  for (final check in _checks) {
    expect(invariants[check], 'pass', reason: check);
  }
  expect(report['deadlockDelta'], 0);
  expect(report['deadlocks'], isEmpty);
}

Future<void> _expectTagRetryCommitted(Connection db) async {
  // The sequence survives rollback. The witness and successful use-case
  // receipt must have committed in the same transaction for that target.
  final matching = await _scalar(db, '''
SELECT count(*)
FROM public.soak_tag_settings witness
JOIN public.person_tag_op_log receipt
  ON receipt.owner_id = witness.owner_id AND receipt.xmin = witness.xmin
JOIN soak_fixture_phantoms fixture
  ON fixture.id = witness.phantom_id AND fixture.owner_id = witness.owner_id
WHERE receipt.result->>'ok' = 'true'
  AND witness.operation_key = (SELECT last_value FROM public.soak_failed_tag WHERE is_called)
''');
  expect(
    matching,
    isPositive,
    reason: 'The failed tag add must commit on retry',
  );
}

Future<void> _expectCommittedAnchorAction(Connection db) async {
  final matching = await _scalar(db, '''
SELECT count(*)
FROM public.constellation_anchor_op_log receipt
JOIN soak_fixture_owners fixture ON fixture.owner_id = receipt.viewer_id
WHERE octet_length(receipt.fingerprint) = 32 AND receipt.revision > 0
  AND NOT EXISTS (
    SELECT 1 FROM soak_original_anchor_ops original
    WHERE (original.viewer_id, original.client_op_id) =
          (receipt.viewer_id, receipt.client_op_id)
  )
''');
  expect(
    matching,
    isPositive,
    reason: 'A fixture owner committed an anchor batch',
  );
}

Future<void> _assertUnscopedWriteRejected(Connection db) async {
  // The sequence increment survives the rollback and remains observable.
  final wait = Stopwatch()..start();
  while (await _scalar(db, 'SELECT is_called FROM public.soak_tag_attempts') ==
      false) {
    if (wait.elapsed > const Duration(seconds: 60)) {
      fail('The soak never attempted to add a private tag membership.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await expectLater(
    db.runTx((tx) async {
      await tx.execute('''
UPDATE public.phantom SET display_name = display_name
WHERE id = (SELECT min(id) FROM public.phantom)
''');
    }),
    throwsA(
      isA<ServerException>().having(
        (error) => error.message,
        'message',
        contains('Owner scope required for UPDATE on public.phantom'),
      ),
    ),
  );
}

void _expectActionMeasurements(_Report report) {
  final deadline = _smokeDuration.inMilliseconds;
  expect(report['configuredDurationMs'], deadline);
  final elapsed = report['elapsedMs']! as num;
  expect(elapsed, greaterThanOrEqualTo(deadline));
  final actions = _actions(report);
  expect(actions, isNotEmpty);
  expect(report['actionCount'], actions.length);

  final samples = <String, List<num>>{};
  for (final entry in actions) {
    final type = entry['action']! as String;
    final started = entry['startedAtMs']! as num;
    final latency = entry['latencyMs']! as num;
    expect(started, allOf(isNonNegative, lessThan(deadline)), reason: type);
    expect(latency, isNonNegative, reason: type);
    expect(started + latency, lessThanOrEqualTo(elapsed + 1), reason: type);
    samples.putIfAbsent(type, () => []).add(latency);
  }

  final weights = _object(report['actionWeights']);
  final counts = _object(report['actionCounts']);
  final latency = _object(report['latencyMs']);
  expect(weights.length, greaterThan(1));
  expect(counts.keys, unorderedEquals(weights.keys));
  expect(counts.keys, containsAll(samples.keys));
  expect(latency.keys, containsAll(samples.keys));
  for (final MapEntry(key: type, value: weight) in weights.entries) {
    expect(weight, isNonNegative, reason: type);
    final times = samples[type] ?? <num>[];
    expect(counts[type], times.length, reason: type);
    if ((weight! as num) > 0) {
      expect(
        counts[type],
        greaterThanOrEqualTo(1),
        reason: 'The fixed-seed five-minute run must exercise $type',
      );
    }
    if (times.isEmpty) continue;
    times.sort();
    final stats = _object(latency[type]);
    expect(stats['count'], times.length, reason: type);
    expect(stats['max'], closeTo(times.last, 1), reason: type);
    for (final (label, fraction) in [('p50', .50), ('p99', .99)]) {
      // Permit both interpolated and nearest-rank percentiles, and ms rounding.
      final rank = times.length * fraction;
      final low = (rank.floor() - 1).clamp(0, times.length - 1);
      final high = rank.ceil().clamp(0, times.length - 1);
      expect(
        stats[label],
        inInclusiveRange(times[low] - 1, times[high] + 1),
        reason: '$type $label',
      );
    }
    expect(stats['p50'], lessThanOrEqualTo(stats['p99']! as num), reason: type);
  }
}

void _expectSkew(_Report report) {
  final targets = _object(report['hotTargets']);
  for (final kind in ['owners', 'pairs', 'requests']) {
    final shares = _object(targets[kind]);
    final populationShare = shares['populationShare']! as num;
    expect(
      populationShare,
      allOf(isPositive, lessThan(1)),
      reason: kind,
    );
    expect(shares['targetShare'], lessThanOrEqualTo(1), reason: kind);
    expect(
      shares['targetShare'],
      greaterThan(populationShare),
      reason: kind,
    );
  }
}

List<_Report> _events(String log) {
  final events = <_Report>[];
  for (final line in const LineSplitter().convert(log)) {
    try {
      final value = jsonDecode(line);
      if (value is _Report && value['event'] != null) events.add(value);
    } on FormatException {
      // Other server diagnostics are allowed on stderr.
    }
  }
  return events;
}

Future<void> _installDeadlockProbe(Connection db) async {
  await db.execute('CREATE SEQUENCE public.soak_tag_deadlock_attempts');
  await db.execute('CREATE SEQUENCE public.soak_invite_deadlock_attempts');
  await db.execute('CREATE SEQUENCE public.soak_failed_invite');
  await db.execute('''
CREATE TABLE public.soak_accepted_invite (
  operation_key bigint NOT NULL,
  accepted_at timestamptz NOT NULL
)
''');
  // Two real action transactions take opposite locks. Only the first call
  // on each path enters the rendezvous, so the victim can retry normally.
  await db.execute(r'''
CREATE FUNCTION public.soak_deadlock_probe() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  first_key integer := TG_ARGV[1]::integer;
  second_key integer := 3 - first_key;
  deadline timestamptz := clock_timestamp() + interval '8 seconds';
  operation_key bigint;
BEGIN
  IF first_key = 2 THEN
    operation_key := greatest(1, hashtextextended(
      json_build_array(NEW.id, NEW.invited_id)::text, 0
    ) & 9223372036854775807);
    IF TG_WHEN = 'AFTER' THEN
      INSERT INTO public.soak_accepted_invite VALUES (operation_key, NEW.accepted_at);
      RETURN NEW;
    END IF;
  END IF;
  IF nextval(TG_ARGV[0]::regclass) <> 1 THEN
    RETURN NEW;
  END IF;
  IF first_key = 1 THEN
    -- Let the invite backend run its deadlock check first.
    PERFORM set_config('deadlock_timeout', '2s', true);
  ELSE
    PERFORM setval('public.soak_failed_invite', operation_key);
  END IF;
  PERFORM pg_advisory_xact_lock(781, first_key);
  WHILE NOT EXISTS (
    SELECT 1 FROM pg_locks
    WHERE database = (SELECT oid FROM pg_database WHERE datname = current_database())
      AND locktype = 'advisory' AND objsubid = 2 AND granted
      AND classid::integer = 781 AND objid::integer = second_key
  ) LOOP
    IF clock_timestamp() >= deadline THEN
      RAISE EXCEPTION 'The other soak action never reached the deadlock probe';
    END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  PERFORM pg_advisory_xact_lock(781, second_key);
  RETURN NEW;
END;
$$
''');
  await db.execute('''
CREATE TRIGGER soak_deadlock_tag BEFORE INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.soak_deadlock_probe('public.soak_tag_deadlock_attempts', '1')
''');
  await db.execute('''
CREATE TRIGGER soak_deadlock_invite BEFORE UPDATE OF invited_id ON public.invitation
FOR EACH ROW WHEN (OLD.invited_id IS NULL AND NEW.invited_id IS NOT NULL
                   AND NEW.invite_origin = 'existing_account')
EXECUTE FUNCTION public.soak_deadlock_probe('public.soak_invite_deadlock_attempts', '2')
''');
  await db.execute('''
CREATE TRIGGER soak_witness_accepted_invite AFTER UPDATE OF invited_id ON public.invitation
FOR EACH ROW WHEN (OLD.invited_id IS NULL AND NEW.invited_id IS NOT NULL
                   AND NEW.invite_origin = 'existing_account')
EXECUTE FUNCTION public.soak_deadlock_probe('public.soak_invite_deadlock_attempts', '2')
''');
}

Future<void> _expectInviteRetryCommitted(Connection db) async {
  final matching = await _scalar(db, '''
SELECT count(*) FROM public.soak_accepted_invite
WHERE operation_key = (
  SELECT last_value FROM public.soak_failed_invite WHERE is_called
)
''');
  expect(
    matching,
    1,
    reason: 'Retry must accept the same invite for the same joiner',
  );
}

String _normalizedStatement(String statement) =>
    statement.trim().replaceAll(RegExp(r'\s+'), ' ');

Future<List<List<String>>> _postgresDeadlockStatements({
  required String databaseOid,
  required DateTime since,
}) async {
  final env = Platform.environment;
  final container =
      env['TENTURA_TEST_PG_LOG_CONTAINER'] ??
      (env['POSTGRES_PORT'] == '5433' ? 'postgres-test' : 'postgres');
  final logs = await Process.run('timeout', [
    '--kill-after=2s',
    '8s',
    'docker',
    'logs',
    '--since',
    since.toIso8601String(),
    container,
  ]);
  expect(
    logs.exitCode,
    0,
    reason: 'Read server logs for $container. ${logs.stderr}',
  );

  // The text log begins a new record at each timestamp. The DETAIL
  // continuation holds one outer SQL statement per deadlocked process.
  final patterns = RegExp(
    r'^.*\[(\d+)\][ \t]+ERROR:[ \t]+deadlock detected[^\n]*\n'
    r'[^\n]*\[\1\][ \t]+DETAIL:([^\n]*\n(?:[ \t][^\n]*\n)*)',
    multiLine: true,
  );
  final participants = RegExp(r'^[ \t]+Process \d+:[ \t]*', multiLine: true);
  final entries = <List<String>>[];
  for (final match in patterns.allMatches('${logs.stdout}\n${logs.stderr}')) {
    final details = match[2]!;
    if (!details.contains('advisory lock [$databaseOid,781,')) continue;
    final processLines = participants.allMatches(details).toList();
    final statements = [
      for (var index = 0; index < processLines.length; index++)
        _normalizedStatement(
          details.substring(
            processLines[index].end,
            index + 1 == processLines.length
                ? details.length
                : processLines[index + 1].start,
          ),
        ),
    ]..sort();
    expect(statements, hasLength(2), reason: details);
    expect(statements, everyElement(isNotEmpty), reason: details);
    entries.add(statements);
  }
  return entries;
}

Future<int> _waitForDeadlockDelta(Connection db, int before) async {
  final clock = Stopwatch()..start();
  var delta = await _deadlocks(db) - before;
  while (delta == 0 && clock.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    delta = await _deadlocks(db) - before;
  }
  return delta;
}

const _corruptions = [
  (
    check: 'no lost tag membership',
    before: '''
CREATE TEMP TABLE soak_original AS
SELECT membership_id FROM public.phantom_tag_member
''',
    corrupt: '''
DELETE FROM public.phantom_tag_member
WHERE membership_id = (
  SELECT m.membership_id FROM public.phantom_tag_member m
  WHERE NOT EXISTS (SELECT 1 FROM soak_original o WHERE o.membership_id = m.membership_id)
  ORDER BY m.membership_id LIMIT 1
)
''',
  ),
  (
    check: 'no lost pin',
    before: '''
CREATE TEMP TABLE soak_original AS
SELECT id FROM public.constellation_anchor
''',
    corrupt: '''
DELETE FROM public.constellation_anchor
WHERE id = (
  SELECT a.id FROM public.constellation_anchor a
  WHERE a.tombstone_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM soak_original o WHERE o.id = a.id)
  ORDER BY a.id LIMIT 1
)
''',
  ),
  (
    check: 'trust rows match votes',
    before: '''
CREATE TEMP TABLE soak_original AS
SELECT subject, object, amount FROM public.vote_user
''',
    corrupt: '''
UPDATE public.user_trust_edge SET trust_w = 0, target_w = 0
WHERE (subject, object) = (
  SELECT v.subject, v.object FROM public.vote_user v
  JOIN public.user_trust_edge e USING (subject, object)
  WHERE v.amount = 1 AND e.trust_w > 0 AND e.target_w > 0
    AND NOT EXISTS (
      SELECT 1 FROM soak_original o
      WHERE (o.subject, o.object, o.amount) = (v.subject, v.object, v.amount)
    )
  ORDER BY v.subject, v.object LIMIT 1
)
''',
  ),
];

Future<void> _exposePrivateContactThroughGraph(Connection db) async {
  // Change only a named §11 read in this run's throwaway database.
  await db.execute(r'''
CREATE OR REPLACE FUNCTION public.graph(focus text, context text, positive_only boolean, hasura_session json)
RETURNS SETOF public.graph_score LANGUAGE sql STABLE AS $$
  SELECT hasura_session->>'x-hasura-user-id', p.id, 0::double precision,
         0::double precision, 1, 1
  FROM public.phantom p WHERE p.owner_id <> hasura_session->>'x-hasura-user-id'
$$
''');
  final exposed = await _scalar(db, '''
SELECT count(*)
FROM (SELECT id FROM public."user" ORDER BY id LIMIT 1) viewer
CROSS JOIN LATERAL public.graph(
  viewer.id, 'default', true, json_build_object('x-hasura-user-id', viewer.id)
) g
JOIN public.phantom p ON p.id = g.dst AND p.owner_id <> viewer.id
''');
  expect(exposed, isPositive, reason: 'The graph read must expose private IDs');
}

void main() {
  test(
    'the seed is logged before actions and replays the ordered choices',
    () async {
      final run = await runLockGate(['soak', '--duration=2s'], limit: '45s');
      final original = readReport(run, 'unpaused soak');
      final events = _events(run.err);
      final seedIndex = events.indexWhere((event) => event['event'] == 'seed');
      final firstAction = events.indexWhere(
        (event) => event['event'] == 'action-start',
      );
      expect(seedIndex, isNonNegative, reason: run.err);
      expect(firstAction, greaterThan(seedIndex), reason: run.err);
      final seed = events[seedIndex]['seed']! as int;
      expect(original['seed'], seed);
      final choices = _choices(original);
      expect(choices.toSet(), hasLength(greaterThan(1)));
      final first = events[firstAction];
      expect((first['action'], first['actor'], first['target']), choices.first);

      final replay = readReport(
        await runLockGate([
          'soak',
          '--duration=2s',
          '--seed=$seed',
        ], limit: '45s'),
        'soak seed replay',
      );
      expect(replay['seed'], seed);
      expect(_choices(replay), orderedEquals(choices));
    },
  );

  test(
    'a five-minute soak reports real calls, contention measurements and invariant results',
    () async {
      await _withSoak(['--duration=5m', '--seed=$_seed'], (
        db,
        resume,
      ) async {
        await _recordFixture(db);
        expect(
          await _scalar(db, 'SELECT count(*) FROM public.phantom'),
          greaterThanOrEqualTo(30),
        );
        expect(
          await _scalar(
            db,
            'SELECT count(*) FROM public.phantom_pending_forward',
          ),
          isPositive,
        );
        expect(
          await _scalar(db, 'SELECT count(*) FROM public.phantom_merge_job'),
          isPositive,
        );
        final deadlocksBefore = await _deadlocks(db);
        await _installTagWriteProbe(db);

        final clock = Stopwatch()..start();
        final report = await resume(
          during: () => _assertUnscopedWriteRejected(db),
        );
        expect(
          clock.elapsedMilliseconds,
          greaterThanOrEqualTo(_smokeDuration.inMilliseconds),
        );
        expect(
          report['elapsedMs'],
          lessThanOrEqualTo(clock.elapsedMilliseconds + 1),
        );
        expect(report['seed'], _seed);
        _expectActionMeasurements(report);
        _expectSkew(report);
        final counts = _object(report['actionCounts']);
        expect(counts['tag ops'], isPositive);
        expect(counts['anchor batch'], isPositive);
        await _expectTagRetryCommitted(db);
        await _expectCommittedAnchorAction(db);

        final observed = await db.execute('''
SELECT DISTINCT deadlock_timeout, log_lock_waits, owner_scope_enforce
FROM public.soak_tag_settings
''');
        expect(observed.map((row) => row.toList()), [
          ['100ms', 'on', 'on'],
        ]);
        expect(
          report['postgresSettings'],
          containsPair('deadlock_timeout', '100ms'),
        );
        expect(
          report['postgresSettings'],
          containsPair('log_lock_waits', 'on'),
        );
        expect(
          report['postgresSettings'],
          containsPair('assert_owner_scope', 'on'),
        );
        final deadlockDelta = await _deadlocks(db) - deadlocksBefore;
        expect(
          deadlockDelta,
          0,
          reason: 'This run injects a serialization error',
        );
        expect(report['deadlockDelta'], deadlockDelta);
        expect(report['deadlocks'], isEmpty);

        final retries = _object(report['retriesByPath']);
        expect(retries['tag ops'], 1);
        for (final MapEntry(key: path, value: count) in retries.entries) {
          if (path != 'tag ops') expect(count, 0, reason: path);
        }
        final invariants = _object(report['invariants']);
        for (final check in _checks) {
          expect(invariants[check], 'pass', reason: check);
        }
      }, limit: '335s');
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'a soak with a failed action exits nonzero even when all invariants pass',
    () async {
      await _withSoak(['--duration=2s', '--seed=$_seed'], (db, resume) async {
        await _installTagFailure(
          db,
          "RAISE EXCEPTION 'invalid membership' USING ERRCODE = '23514';",
        );
        _expectFailedTagActions(await resume(), sqlstate: '23514', retries: 0);
      }, fails: true);
    },
  );

  test('a soak with exhausted retries exits nonzero', () async {
    await _withSoak(['--duration=2s', '--seed=$_seed'], (db, resume) async {
      await _installTagFailure(
        db,
        "RAISE EXCEPTION 'persistent serialization conflict' USING ERRCODE = '40001';",
      );
      _expectFailedTagActions(await resume(), sqlstate: '40001', retries: 2);
    }, fails: true);
  });

  test('a soak with a lock timeout exits nonzero', () async {
    await _withSoak(['--duration=2s', '--seed=$_seed'], (db, resume) async {
      await db.execute(
        'CREATE TABLE public.soak_guard (id integer PRIMARY KEY)',
      );
      await db.execute('INSERT INTO public.soak_guard VALUES (1)');
      await _installTagFailure(db, '''
        PERFORM set_config('lock_timeout', '100ms', true);
        PERFORM id FROM public.soak_guard WHERE id = 1 FOR UPDATE;
      ''');
      final report = await db.runTx((tx) async {
        await tx.execute(
          'SELECT id FROM public.soak_guard WHERE id = 1 FOR UPDATE',
        );
        return resume();
      });
      _expectFailedTagActions(report, sqlstate: '55P03', retries: 0);
    }, fails: true);
  });

  test(
    'duplicate active merges and expired unfinished jobs fail the soak',
    () async {
      await _withSoak(['--duration=1s', '--seed=$_seed'], (
        db,
        resume,
      ) async {
        // Deliberately corrupt fixture state, without replacing any soak action.
        final duplicateMerges = await db.runTx((tx) async {
          await tx.execute('''
SELECT set_config('tentura.owner_scopes', json_build_array(owner_id)::text, true)
FROM public.phantom_merge_job ORDER BY id LIMIT 1
''');
          return tx.execute('''
INSERT INTO public.phantom_merge (id, phantom_id, owner_id, user_id, origin, undo)
SELECT 'soak-duplicate-' || n, job.phantom_id, job.owner_id, job.user_id,
       job.origin, '{}'::jsonb
FROM (SELECT * FROM public.phantom_merge_job ORDER BY id LIMIT 1) AS job
CROSS JOIN generate_series(1, 2) AS n
''');
        });
        expect(duplicateMerges.affectedRows, 2);
        final expiredJob = await db.execute('''
UPDATE public.phantom_merge_job
SET state = 'failed', lease_owner = 'soak-test', lease_until = now() - interval '1 minute'
WHERE id = (SELECT min(id) FROM public.phantom_merge_job)
''');
        expect(expiredJob.affectedRows, 1);

        final invariants = _object((await resume())['invariants']);
        expect(invariants['at most one merge per phantom'], 'fail');
        expect(invariants['no job stuck past its lease'], 'fail');
      }, fails: true);
    },
  );

  test(
    'the report matches the PostgreSQL deadlock log and the invite retry commits',
    () async {
      await _withSoak(['--duration=30s', '--seed=$_seed'], (db, resume) async {
        final before = await _deadlocks(db);
        final databaseOid =
            (await _scalar(db, '''
SELECT oid::text FROM pg_database WHERE datname = current_database()
'''))!
                as String;
        await _installDeadlockProbe(db);
        final started = DateTime.timestamp();
        final report = await resume();

        final delta = await _waitForDeadlockDelta(db, before);
        expect(delta, 1);
        expect(report['deadlockDelta'], delta);
        final logged = await _postgresDeadlockStatements(
          databaseOid: databaseOid,
          since: started,
        );
        expect(logged, hasLength(delta));
        expect(
          logged.single,
          unorderedEquals([
            matches(
              RegExp(
                r'insert\s+into\s+("?public"?\.)?"?phantom_tag_member',
                caseSensitive: false,
              ),
            ),
            matches(
              RegExp(
                r'update\s+("?public"?\.)?"?invitation',
                caseSensitive: false,
              ),
            ),
          ]),
        );
        final reported = (report['deadlocks']! as List<Object?>)
            .map(_object)
            .map((entry) {
              return (entry['statements']! as List<Object?>)
                  .cast<String>()
                  .map(_normalizedStatement)
                  .toList()
                ..sort();
            });
        expect(reported, unorderedEquals(logged));

        await _expectInviteRetryCommitted(db);
        final retries = _object(report['retriesByPath']);
        expect(retries['invite accept'], 1);
        for (final MapEntry(key: path, value: count) in retries.entries) {
          if (path != 'invite accept') expect(count, 0, reason: path);
        }
      }, limit: '70s');
    },
  );

  for (final (:check, :before, :corrupt) in _corruptions) {
    test('a post-action violation fails the "$check" invariant', () async {
      await _withSoak(
        ['--duration=15s', '--seed=$_seed'],
        (db, resume) async {
          await db.execute(before);
          final invariants = _object((await resume())['invariants']);
          for (final name in _checks) {
            expect(
              invariants[name],
              name == check ? 'fail' : 'pass',
              reason: name,
            );
          }
        },
        fails: true,
        beforeChecks: (db) async {
          expect(
            (await db.execute(corrupt)).affectedRows,
            1,
            reason: 'Corrupt a row created or updated by a soak action',
          );
        },
      );
    });
  }

  test('an exposed private contact fails the privacy suite and soak', () async {
    await _withSoak(
      ['--duration=2s', '--seed=$_seed'],
      (db, resume) async {
        final invariants = _object((await resume())['invariants']);
        for (final name in _checks) {
          expect(
            invariants[name],
            name == 'privacy suite' ? 'fail' : 'pass',
            reason: name,
          );
        }
      },
      fails: true,
      beforeChecks: _exposePrivateContactThroughGraph,
    );
  });
}
