@Tags(['lock-gate', 'pg', 'multi-connection'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/postgres_observation.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import '../../test/support/session_database_di_harness.dart';
import 'collision_fixture.dart';
import 'matrix_cli_test_support.dart';
import 'matrix_invitation_pg_test_support.dart';
import 'mixed_anchor_erasure_pg_test_support.dart';
import 'path_table.dart';
import 'scenario_actions.dart';
import 'scenario_registry.dart' as registry;

const _tag = (path: 'tag ops', point: LockStepHook.tagAfterScope);
const _restore = (
  path: 'tag ops',
  point: LockStepHook.tagRestoreBeforeMemberFk,
);
const _erase = (
  path: 'account erasure',
  point: LockStepHook.erasureAfterUserDeleteLock,
);
const _manualLink = (
  path: 'manual link',
  point: LockStepHook.manualLinkAfterInvites,
);
const _tie = (path: 'tie creation', point: LockStepHook.tieAfterScope);
const _accept = (path: 'invite accept', point: LockStepHook.acceptAfterClaim);
const _copy = (path: 'Copy link', point: transactionStart);
const _merge = (path: 'merge job', point: LockStepHook.mergeAfterScope);
const _block = (path: 'block', point: LockStepHook.blockAfterCleanup);
const _blockWrite = (path: 'block', point: LockStepHook.blockAfterBlockWrite);
const _unblock = (path: 'unblock', point: transactionStart);
const _vote = (path: 'votes', point: LockStepHook.votesAfterVoteWrite);
const _engagement = (path: 'delivery', point: deliveryEngagementAfterPair);
const _pendingDelivery = (
  path: 'delivery',
  point: LockStepHook.deliveryBeforeForwardInsert,
);
const _eraseRecipient = (
  path: 'account erasure',
  point: LockStepHook.erasureAfterHierarchy,
);
const _signupForward = (
  path: 'signup',
  point: LockStepHook.signupAfterForwardBeforeVotes,
);
const _voteCounter = (path: 'votes', point: votesAfterSubjectCounter);
const _unmergeVote = (
  path: 'unmerge',
  point: LockStepHook.unmergeAfterVoteDelete,
);
const _ledger = (path: 'ledger', point: LockStepHook.ledgerAfterPair);
const _ledgerBatch = (
  path: 'ledger',
  point: LockStepHook.ledgerAfterProjectedPair,
);
const _reciprocal = (
  path: 'invite accept',
  point: LockStepHook.acceptAfterReciprocalVotes,
);
const _import = (path: 'import', point: LockStepHook.importAfterScope);
const _anchor = (
  path: 'anchor batch',
  point: LockStepHook.anchorBeforeScopeAttempt,
);
const _movePersonAnchor = (
  path: 'anchor batch',
  point: LockStepHook.anchorAfterCursor,
);
const _erasePinnedPerson = (
  path: 'account erasure',
  point: LockStepHook.erasureAnchorBeforeCursor,
);
const _retryStates = {'40001', '40P01'};

List<String> _recordedOutcomes(Map<String, Object?> row) => [
  for (final role in ['first', 'second'])
    _outcome(row[role]! as Map<String, Object?>, '${row['name']} ($role)'),
];

Future<void> _expectObservedPathPoints(
  List<Map<String, Object?>> rows,
) async {
  final declared = await readPathPoints();
  final observed = <String, Set<String>>{};
  for (final row in rows) {
    for (final role in ['first', 'second']) {
      final path = side(row, role).path;
      final fields = row[role]! as Map<String, Object?>;
      final call = fields['call']! as Map<String, Object?>;
      final points = call['points'];
      expect(
        points,
        isA<List<Object?>>(),
        reason: 'Record actual LockStepHook visits for ${row['name']} ($role)',
      );
      observed
          .putIfAbsent(path, () => {})
          .addAll(
            (points! as List<Object?>).cast<String>(),
          );
    }
  }
  expect(observed.keys, unorderedEquals(declared.keys));
  for (final MapEntry(key: path, value: points) in declared.entries) {
    expect(
      observed[path],
      unorderedEquals(points),
      reason: 'Checkpoints reached by $path',
    );
  }
}

void _expectFirstCheckpointVisit(Map<String, Object?> row) {
  final first = side(row, 'first');
  if (first.point == transactionStart) return;
  expect(
    row['first'],
    containsPair('call', containsPair('points', contains(first.point))),
    reason: '${row['name']}: first caller must visit ${first.point}',
  );
}

void _expectFirstHeldAtSecondStart(Map<String, Object?> row) {
  final first = side(row, 'first');
  // The final call report also includes visits and completion after release.
  // These fields describe the first caller at the instant the second starts.
  expect(
    row['first'],
    containsPair(
      'call',
      allOf([
        containsPair('heldAtSecondStart', first.point),
        containsPair('pausedAtSecondStart', true),
        containsPair('completedAtSecondStart', false),
        if (first.point == transactionStart)
          containsPair('transactionStartedAtSecondStart', true),
      ]),
    ),
    reason:
        '${row['name']}: first caller must still be held at '
        '${first.point} when the second caller starts',
  );
}

String _outcome(Map<String, Object?> side, String reason) {
  // Compare the label with evidence from the use-case boundary and its
  // PostgreSQL transaction attempts for this side.
  final call = side['call']! as Map<String, Object?>;
  final completion = call['completion'];
  expect(completion, isIn(['returned', 'threw']), reason: reason);
  final sqlState = call['sqlstate'];
  expect(sqlState, anyOf(isNull, matches(r'^[0-9A-Z]{5}$')), reason: reason);
  if (completion == 'returned') expect(sqlState, isNull, reason: reason);

  // Only a later commit of the same transaction counts as a server retry.
  // A worker can roll back work, record a recovery action, and return.
  final transactions = (call['transactions']! as List<Object?>)
      .cast<List<Object?>>();
  var retried = false;
  for (final transaction in transactions) {
    final attempts = transaction.cast<Map<String, Object?>>();
    expect(attempts, isNotEmpty, reason: reason);
    for (final (index, attempt) in attempts.indexed) {
      final result = attempt['result'];
      final state = attempt['sqlstate'];
      expect(result, isIn(['committed', 'rolled back']), reason: reason);
      expect(state, anyOf(isNull, matches(r'^[0-9A-Z]{5}$')), reason: reason);
      if (result == 'committed') {
        expect(state, isNull, reason: reason);
        expect(index, attempts.length - 1, reason: reason);
      }
    }
    if (attempts.last['result'] == 'committed' &&
        attempts.any((attempt) => _retryStates.contains(attempt['sqlstate']))) {
      retried = true;
    }
  }
  final expected = switch ((completion, sqlState, retried)) {
    ('threw', '55P03', _) => 'lock timeout',
    ('threw', _, _) => 'user-visible error',
    ('returned', _, true) => 'retried',
    _ => 'success',
  };
  expect(side['outcome'], expected, reason: reason);
  return side['outcome']! as String;
}

Future<String> _nameOf(ScenarioSide first, ScenarioSide second) async {
  final rows = scenarios(
    readReport(await runLockGate(['matrix', '--list']), 'matrix --list'),
  );
  return rows.singleWhere(
        (row) => interleaving(row) == (first: first, second: second),
      )['name']!
      as String;
}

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

Future<ToolResult> _runWithInterruptedFirstCaller(
  String name,
  Future<void> Function(Connection, Future<void> Function()) interrupt,
) async {
  final process = await startLockGate(
    ['matrix', '--scenario=$name', '--pause-before=run'],
    limit: '90s',
  );
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final err = utf8.decoder.bind(process.stderr).join();
  try {
    if (!await lines.moveNext()) {
      fail(
        'Expected a ready fixture for $name. '
        'Exit ${await process.exitCode}: ${await err}',
      );
    }
    final ready = jsonDecode(lines.current) as Map<String, Object?>;
    final db = await _connect(ready['database']! as String);
    try {
      await interrupt(db, () async {
        process.stdin.writeln('run');
        await process.stdin.close();
      });
    } finally {
      await db.close();
    }
    final out = <String>[];
    while (await lines.moveNext()) {
      out.add(lines.current);
    }
    return (code: await process.exitCode, out: out.join('\n'), err: await err);
  } finally {
    await process.stdin.close();
    await lines.cancel();
    await process.exitCode;
  }
}

Future<void> _revokeInvitations(
  Connection db,
  Future<void> Function() start,
) async {
  // Action preparation has already resolved the invite ID. Revoke the
  // invite before the caller starts so it exits before the claim hook.
  final revoked = await db.execute('''
DELETE FROM public.invitation
WHERE user_id = (SELECT id FROM public."user" WHERE display_name = 'Blair')
  AND invited_id IS NULL
''');
  expect(revoked.affectedRows, greaterThan(0));
  await start();
}

Future<void> _interruptImport(
  Connection db,
  Future<void> Function() start,
) async {
  await db.execute('''
SELECT pg_advisory_lock(hashtextextended('owner_graph:' || id, 4242))
FROM public."user" WHERE display_name = 'Blair'
''');
  await _cancelBlockedCaller(db, start);
}

Future<void> _interruptCopyLink(
  Connection db,
  Future<void> Function() start,
) => db.runTx((tx) async {
  // Copy link reads the current invitation before it opens a transaction.
  await tx.execute('LOCK TABLE public.invitation IN ACCESS EXCLUSIVE MODE');
  await _cancelBlockedCaller(tx, start);
});

Future<void> _cancelBlockedCaller(
  Session db,
  Future<void> Function() start,
) async {
  await start();
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 6)) {
    await db.execute('SELECT pg_stat_clear_snapshot()');
    final waiting = await db.execute('''
SELECT pid FROM pg_stat_activity
WHERE datname = current_database()
  AND pg_backend_pid() = ANY(pg_blocking_pids(pid))
''');
    if (waiting.isNotEmpty) {
      final pid = waiting.single.single;
      final cancelled = await db.execute(
        Sql.named('SELECT pg_cancel_backend(@pid::int)'),
        parameters: {'pid': pid},
      );
      expect(cancelled.single.single, isTrue);
      while (clock.elapsed < const Duration(seconds: 6)) {
        final stillWaiting = await db.execute(
          Sql.named(
            'SELECT pg_backend_pid() = ANY(pg_blocking_pids(@pid::int))',
          ),
          parameters: {'pid': pid},
        );
        if (stillWaiting.single.single == false) return;
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      fail('The blocked statement did not acknowledge cancellation');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  fail('The first caller must wait on the fixture lock before cancellation');
}

void _expectRejectedScenario(ToolResult result, String name, String point) {
  expect(
    result,
    isA<ToolResult>()
        .having((result) => result.code, 'exit code', isNot(0))
        .having(
          (result) => result.err,
          'stderr',
          allOf(contains(name), contains(point)),
        )
        .having((result) => result.out, 'output after readiness', isEmpty),
    reason: '$name must fail without a scenario report',
  );
}

Future<void> _withFixture(
  List<String> command,
  Future<void> Function(
    Connection connection,
    String database,
    Future<Map<String, Object?>> Function() resume,
  )
  inspect,
) async {
  final process = await startLockGate(command, limit: '90s');
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final err = utf8.decoder.bind(process.stderr).join();
  try {
    if (!await lines.moveNext()) {
      fail(
        'Expected a ready fixture from ${command.join(' ')}. '
        'Exit ${await process.exitCode}: ${await err}',
      );
    }
    final ready = jsonDecode(lines.current) as Map<String, Object?>;
    final database = ready['database']! as String;
    final connection = await _connect(database);
    try {
      expect(
        (await connection.execute(
          'SHOW tentura.owner_scope_enforce',
        )).single.single,
        'on',
      );
      await inspect(connection, database, () async {
        process.stdin.writeln('run');
        await process.stdin.flush();
        final hasReport = await lines.moveNext().timeout(
          const Duration(seconds: 12),
          onTimeout: () {
            process.kill();
            throw TimeoutException(
              'Both scenario sides must finish after release',
            );
          },
        );
        if (!hasReport) {
          fail(
            'Expected a scenario report. Exit ${await process.exitCode}: ${await err}',
          );
        }
        return jsonDecode(lines.current) as Map<String, Object?>;
      });
    } finally {
      await connection.close();
    }
    await process.stdin.close();
    expect(await lines.moveNext(), isFalse, reason: 'One report per scenario');
    expect(await process.exitCode, 0, reason: await err);
  } finally {
    await process.stdin.close();
    await lines.cancel();
    await process.exitCode;
  }
}

Future<void> _withPausedScenario(
  ScenarioSide first,
  ScenarioSide second,
  Future<void> Function(
    Connection connection,
    String database,
    Future<List<String>> Function() run,
  )
  inspect, {
  Matcher? firstCall,
}) async {
  final name = await _nameOf(first, second);
  await _withFixture(
    ['matrix', '--scenario=$name', '--pause-before=run'],
    (connection, database, resume) async {
      await inspect(connection, database, () async {
        final row = scenarios(await resume()).single;
        expect(row['name'], name);
        expect(interleaving(row), (first: first, second: second));
        if (firstCall != null) {
          expect((row['first']! as Map<String, Object?>)['call'], firstCall);
        }
        return _recordedOutcomes(row);
      });
    },
  );
}

Matcher _callWithRollback(String sqlState) => containsPair(
  'transactions',
  contains(
    contains(
      allOf(
        containsPair('result', 'rolled back'),
        containsPair('sqlstate', sqlState),
      ),
    ),
  ),
);

Future<void> _installWaitProbe(Connection db) async {
  await db.execute('''
CREATE TABLE public.matrix_write_probe (
  sequence_number bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  transaction_id text NOT NULL,
  action text NOT NULL,
  owner_id text NOT NULL,
  phantom_ids text[] NOT NULL,
  has_waiter boolean NOT NULL,
  UNIQUE (transaction_id, action)
)
''');
  await db.execute(r'''
CREATE FUNCTION public.matrix_probe_write() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.matrix_write_probe (transaction_id, action, owner_id, phantom_ids, has_waiter)
  SELECT pg_current_xact_id()::text, TG_ARGV[0], to_jsonb(NEW)->>TG_ARGV[1],
    array_remove(ARRAY[
      to_jsonb(NEW)->>'phantom_id',
      to_jsonb(NEW)->>'from_phantom_id',
      to_jsonb(NEW)->>'to_phantom_id'
    ], NULL),
    EXISTS (
    SELECT 1 FROM pg_stat_activity AS activity
    WHERE activity.datname = current_database()
      AND pg_backend_pid() = ANY(pg_blocking_pids(activity.pid))
  ) ON CONFLICT (transaction_id, action) DO NOTHING;
  RETURN NEW;
END;
$$
''');
  await db.execute('''
CREATE TRIGGER matrix_probe_tag_write
BEFORE INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.matrix_probe_write('tag ops', 'owner_id')
''');
  await db.execute('''
CREATE TRIGGER matrix_probe_tie_write
BEFORE INSERT ON public.phantom_tie
FOR EACH ROW EXECUTE FUNCTION public.matrix_probe_write('tie creation', 'author_id')
''');
}

Future<Result> _observedWrites(Connection db) => db.execute('''
SELECT transaction_id, action, owner_id, phantom_ids, has_waiter
FROM public.matrix_write_probe ORDER BY sequence_number
''');

Future<void> _installBlockPairProbe(Connection db) async {
  await db.execute('''
CREATE TABLE public.matrix_block_pair_witness (
  sequence_number bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  operation text NOT NULL,
  blocker_id text NOT NULL,
  blocked_id text NOT NULL,
  xact_id text NOT NULL,
  has_pair_lock boolean NOT NULL
)
''');
  await db.execute(r'''
CREATE FUNCTION public.matrix_observe_block_pair() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  edge public.user_block;
BEGIN
  IF TG_OP = 'INSERT' THEN
    edge := NEW;
  ELSE
    edge := OLD;
  END IF;
  IF edge.origin_id = edge.blocked_id THEN
    INSERT INTO public.matrix_block_pair_witness
      (operation, blocker_id, blocked_id, xact_id, has_pair_lock)
    VALUES (
      TG_OP, edge.blocker_id, edge.blocked_id, pg_current_xact_id()::text,
      public.matrix_holds_key(edge.blocker_id || chr(31) || edge.blocked_id)
    );
  END IF;
  RETURN NULL;
END;
$$
''');
  // The use cases project trust after changing the row. At the deferred
  // trigger both the row change and the directed advisory key are observable.
  await db.execute('''
CREATE CONSTRAINT TRIGGER matrix_observe_block_pair
AFTER INSERT OR DELETE ON public.user_block DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.matrix_observe_block_pair()
''');
}

Future<void> _installTagFault(Connection db, String fault) async {
  // Sequence increments survive rollback and distinguish a retry from a
  // successful first attempt. Only the tag action writes these memberships.
  await db.execute('CREATE SEQUENCE public.matrix_tag_attempts');
  await db.execute('''
CREATE FUNCTION public.matrix_fault_tag_write() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  IF nextval('public.matrix_tag_attempts') = 1 THEN
    $fault
  END IF;
  RETURN NEW;
END;
\$\$
''');
  await db.execute('''
CREATE TRIGGER matrix_fault_tag_write
BEFORE INSERT ON public.phantom_tag_member
FOR EACH ROW EXECUTE FUNCTION public.matrix_fault_tag_write()
''');
}

Future<int> _attempts(Connection db) async =>
    (await db.execute(
          'SELECT last_value FROM public.matrix_tag_attempts WHERE is_called',
        )).single.single!
        as int;

Future<int> _committedMemberships(Connection db) async =>
    (await db.execute(
          'SELECT count(*) FROM public.phantom_tag_member',
        )).single.single!
        as int;

void main() {
  mixedAnchorErasureTests();

  group('Phantom share pre-approval', () {
    const delivery = (
      path: 'delivery',
      point: LockStepHook.deliveryAfterPostLock,
    );
    const offer = (path: 'offer help', point: transactionStart);
    for (final (first, second) in [(delivery, offer), (offer, delivery)]) {
      test('admits once with ${first.path} paused at ${first.point}', () async {
        final name = await _nameOf(first, second);
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            // Capture the claim before either caller runs. A manual forward
            // from a non-author on the same Request is not this collision.
            final claims = await db.execute('''
SELECT f.id, e.id FROM public.phantom_pending_forward f
JOIN public.beacon b ON b.id = f.beacon_id AND b.user_id = f.sender_id
JOIN public."user" u ON u.id = f.recipient_id
JOIN public.beacon_forward_edge e ON e.beacon_id = b.id AND e.sender_id = b.user_id
  AND e.recipient_id = u.id AND e.cancelled_at IS NULL AND e.preapproved_at IS NULL
WHERE b.title = 'Shared Request' AND u.display_name = 'Casey'
  AND f.forward_edge_id IS NULL AND f.state = 'claimed' AND f.preapproved_at IS NOT NULL
  AND f.preapproval_consumed_at IS NULL AND f.preapproval_revoked_at IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.beacon_help_offer o
                  WHERE o.beacon_id = b.id AND o.user_id = u.id)
''');
            expect(claims, hasLength(1), reason: 'One unspent author claim');
            final claimId = claims.single[0]! as String;
            final edgeId = claims.single[1]! as String;
            // Count committed consumption writes, not just the final timestamp.
            await db.execute('CREATE TABLE consumptions (edge_id text)');
            await db.execute(r'''
CREATE FUNCTION observe_consumption() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.preapproval_consumed_at IS NOT NULL AND
     (TG_OP = 'INSERT' OR OLD.preapproval_consumed_at IS DISTINCT FROM NEW.preapproval_consumed_at) THEN
    INSERT INTO consumptions VALUES (NEW.id);
  END IF;
  RETURN NEW;
END $$
''');
            await db.execute('''
CREATE TRIGGER observe_consumption AFTER INSERT OR UPDATE ON public.beacon_forward_edge
FOR EACH ROW EXECUTE FUNCTION observe_consumption()
''');
            // The order of the calls alone cannot distinguish the two races.
            // At delivery commit the other transaction must either still be
            // paused before its locks (offer first) or waiting on delivery.
            await db.execute('''
CREATE TABLE delivery_overlap (claim_id text, offer_waiting boolean)
''');
            await db.execute(r'''
CREATE FUNCTION observe_delivery_commit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO delivery_overlap
  SELECT NEW.id, pg_backend_pid() = ANY(pg_blocking_pids(pid))
  FROM pg_stat_activity
  WHERE datname = current_database() AND pid <> pg_backend_pid()
    AND backend_type = 'client backend' AND xact_start IS NOT NULL;
  RETURN NEW;
END $$
''');
            await db.execute('''
CREATE CONSTRAINT TRIGGER observe_delivery_commit
AFTER UPDATE ON public.phantom_pending_forward DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW WHEN (OLD.state = 'claimed' AND NEW.state = 'delivered')
EXECUTE FUNCTION observe_delivery_commit()
''');
            // resume bounds the two callers together, including lock waits.
            final row = scenarios(await resume()).single;
            expect(interleaving(row), (first: first, second: second));
            _expectFirstHeldAtSecondStart(row);
            _expectFirstCheckpointVisit(row);
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final role in ['first', 'second']) {
              final side = row[role]! as Map<String, Object?>;
              final call = side['call']! as Map<String, Object?>;
              if (side['path'] == delivery.path) {
                expect(call['points'], contains(delivery.point));
              }
              final transactions = call['transactions']! as List<Object?>;
              expect(transactions, isNotEmpty);
              expect(
                transactions,
                everyElement([
                  {'result': 'committed', 'sqlstate': null},
                ]),
                reason: 'No deadlock or swallowed delivery rollback: $row',
              );
            }
            final admissions = await db.execute(
              Sql.named('''
SELECT o.status, p.room_access, a.action, e.preapproved_at = f.preapproved_at,
       e.preapproval_consumed_at IS NOT NULL, e.preapproval_revoked_at,
       (SELECT count(*) FROM consumptions c WHERE c.edge_id = e.id),
       f.state, f.id, f.forward_edge_id
FROM public.beacon b
JOIN public.beacon_forward_edge e ON e.beacon_id = b.id AND e.sender_id = b.user_id
JOIN public."user" u ON u.id = e.recipient_id AND u.display_name = 'Casey'
JOIN public.beacon_help_offer o ON o.beacon_id = b.id AND o.user_id = u.id
LEFT JOIN public.beacon_participant p ON p.beacon_id = b.id AND p.user_id = u.id
LEFT JOIN public.beacon_help_offer_admission_event a
  ON a.beacon_id = b.id AND a.offer_user_id = u.id
JOIN public.phantom_pending_forward f ON f.id = @claim AND f.forward_edge_id = e.id
  AND f.beacon_id = b.id AND f.sender_id = b.user_id AND f.recipient_id = u.id
WHERE b.title = 'Shared Request' AND e.cancelled_at IS NULL
'''),
              parameters: {'claim': claimId},
            );
            expect(admissions, hasLength(1), reason: 'One offer and admission');
            expect(admissions.single.toList(), [
              0,
              RoomAccessBits.admitted,
              1,
              true,
              true,
              null,
              1,
              'delivered',
              claimId,
              edgeId,
            ]);
            final overlap = await db.execute(
              'SELECT claim_id, offer_waiting FROM delivery_overlap',
            );
            expect(overlap, hasLength(1), reason: 'One concurrent offer');
            expect(
              overlap.single.toList(),
              [claimId, first == delivery],
              reason: first == offer
                  ? 'Keep the offer paused before its locks until the approval commits'
                  : 'The offer must contend with the locked delivery',
            );
          },
        );
      });
    }
  });

  group('Request offer pre-approval', () {
    for (final writer in ['pre-approval set', 'pre-approval revoke']) {
      for (final pauseOffer in [true, false]) {
        final paused = pauseOffer ? 'offer help' : writer;
        final winner = pauseOffer ? writer : 'offer help';
        test(
          '$winner commits while $paused is paused before its locks',
          () async {
            final matches = registry.scenarios.values.where(
              (scenario) =>
                  scenario.first.path == paused &&
                  scenario.second.path == winner,
            );
            expect(
              matches,
              isNotEmpty,
              reason: 'Missing collision: $paused vs $winner',
            );
            await _withFixture(['fixture'], (db, database, _) async {
              await _raceOffer(
                db,
                database,
                matches.first,
                pauseOffer: pauseOffer,
                revoke: writer == 'pre-approval revoke',
              );
            });
          },
        );
      }
    }
  });

  setUpAll(() async {
    await _withFixture(['fixture'], (connection, _, _) async {
      final result = await connection.execute(
        'SELECT count(*) FROM public.phantom',
      );
      expect(result.single.single, greaterThan(0));
      await _installWaitProbe(connection);
      await _installTagFault(
        connection,
        "RAISE EXCEPTION 'serialization conflict' USING ERRCODE = '40001';",
      );
      await installInviteProbe(connection, InviteCollision.phantom);
      await _installBlockPairProbe(connection);
    });
  });

  for (final (first, second) in [
    (_manualLink, _erase),
    (_erase, _manualLink),
  ]) {
    test(
      'owner_erasure_vs_manual_link_parent_fk with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(name, startsWith('owner_erasure_vs_manual_link_parent_fk: '));
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final fixture = (await db.execute('''
SELECT p.owner_id, p.id, i.id
FROM public.phantom p
JOIN public.invitation i ON i.phantom_id = p.id AND i.user_id = p.owner_id
WHERE p.display_name = 'Blair contact 1' AND p.merged_user_id IS NULL
  AND i.invited_id IS NULL
''')).single;
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair(
                      'points',
                      side == _erase
                          ? containsAllInOrder([
                              LockStepHook.erasureAfterHierarchy,
                              _erase.point,
                            ])
                          : first == _manualLink
                          ? contains(_manualLink.point)
                          : isNot(contains(_manualLink.point)),
                    ),
                    containsPair(
                      'transactions',
                      everyElement([
                        {'result': 'committed', 'sqlstate': null},
                      ]),
                    ),
                  ),
                ),
              );
            }
            expect(
              (await db.execute(
                Sql.named('''
SELECT EXISTS (SELECT 1 FROM public."user" WHERE id = @owner),
       EXISTS (SELECT 1 FROM public.phantom WHERE id = @phantom),
       EXISTS (SELECT 1 FROM public.invitation WHERE id = @invite),
       EXISTS (SELECT 1 FROM public.phantom_merge WHERE phantom_id = @phantom)
'''),
                parameters: {
                  'owner': fixture[0],
                  'phantom': fixture[1],
                  'invite': fixture[2],
                },
              )).single,
              [false, false, false, false],
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [(_import, _anchor), (_anchor, _import)]) {
    test(
      'import_chunks_exhaust_anchor_snapshot_retries with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(
          name,
          startsWith('import_chunks_exhaust_anchor_snapshot_retries: '),
        );
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            final importFirst = first == _import;
            expect(
              row[importFirst ? 'first' : 'second'],
              containsPair(
                'call',
                allOf(
                  containsPair(
                    'points',
                    contains(LockStepHook.importAfterScope),
                  ),
                  containsPair(
                    'transactions',
                    List.filled(3, [
                      {'result': 'committed', 'sqlstate': null},
                    ]),
                  ),
                ),
              ),
            );
            expect(
              row[importFirst ? 'second' : 'first'],
              containsPair(
                'call',
                allOf(
                  containsPair(
                    'points',
                    containsAll([
                      LockStepHook.anchorBeforeScopeAttempt,
                      LockStepHook.anchorAfterScopeWait,
                      LockStepHook.anchorAfterCursor,
                    ]),
                  ),
                  containsPair(
                    'transactions',
                    List.filled(2, [
                      {'result': 'committed', 'sqlstate': null},
                    ]),
                  ),
                ),
              ),
              reason: 'Waiting for the scope must leave a usable snapshot.',
            );
            expect(
              (await db.execute('''
SELECT count(*) FROM public.phantom
WHERE display_name LIKE 'Imported neighbour %'
''')).single.single,
              3,
            );
            expect(
              (await db.execute('''
SELECT count(*) FROM public.constellation_anchor
WHERE x_units = 9.5 AND y_units = 18.75 AND tombstone_at IS NULL
''')).single.single,
              1,
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [
    (_movePersonAnchor, _erasePinnedPerson),
    (_erasePinnedPerson, _movePersonAnchor),
  ]) {
    test(
      'erasure_anchor_set_null_vs_cursor with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(name, startsWith('erasure_anchor_set_null_vs_cursor: '));
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final peer = (await db.execute(
              "SELECT id FROM public.\"user\" WHERE display_name = 'Casey'",
            )).single.single;
            final anchorState = Sql.named('''
SELECT a.person_id, a.tombstone_at IS NOT NULL, a.x_units, a.y_units,
       a.revision = c.revision
FROM public.constellation_anchor a
JOIN public."user" u ON u.id = a.viewer_id
JOIN public.constellation_anchor_cursor c ON c.viewer_id = a.viewer_id
WHERE u.display_name = 'Blair' AND a.target_kind = 'PERSON'
  AND a.target_id = @peer
''');
            final parameters = {'peer': peer};
            expect(
              (await db.execute(anchorState, parameters: parameters)).single,
              [peer, false, 1.0, 2.0, true],
            );

            final row = scenarios(await resume()).single;
            for (final role in ['first', 'second']) {
              expect(
                row[role],
                containsPair(
                  'call',
                  isNot(_callWithRollback('40P01')),
                ),
                reason: '$row',
              );
            }
            final anchorFirst = first == _movePersonAnchor;
            expect(
              _recordedOutcomes(row),
              anchorFirst ? ['success', 'success'] : ['success', 'retried'],
              reason: '$row',
            );
            final erasureRole = anchorFirst ? 'second' : 'first';
            final anchorRole = anchorFirst ? 'first' : 'second';
            expect(
              row[erasureRole],
              containsPair(
                'call',
                containsPair(
                  'points',
                  containsAllInOrder([
                    LockStepHook.erasureAfterHierarchy,
                    LockStepHook.erasureAnchorBeforeCursor,
                  ]),
                ),
              ),
            );
            expect(
              row[anchorRole],
              containsPair(
                'call',
                containsPair(
                  'points',
                  contains(LockStepHook.anchorAfterCursor),
                ),
              ),
            );
            expect(
              await db.execute(
                Sql.named('SELECT id FROM public."user" WHERE id = @peer'),
                parameters: parameters,
              ),
              isEmpty,
            );
            expect(
              (await db.execute(anchorState, parameters: parameters)).single,
              [
                null,
                true,
                if (anchorFirst) ...[9.5, 18.75] else ...[1.0, 2.0],
                true,
              ],
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [(_erase, _restore), (_restore, _erase)]) {
    test(
      'tag_restore_parent_disappears_during_fk_check with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(
          name,
          startsWith('tag_restore_parent_disappears_during_fk_check: '),
        );
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final peer = (await db.execute(
              'SELECT id FROM public."user" '
              "WHERE display_name = 'Casey'",
            )).single.single;
            final restoredName = first == _restore
                ? 'Restore first'
                : 'Restore second';
            final tagState = Sql.named('''
SELECT count(DISTINCT tag.id), count(member.person_id)
FROM public.person_tag tag
JOIN public."user" owner ON owner.id = tag.owner_id
LEFT JOIN public.person_tag_member member ON member.tag_id = tag.id
WHERE owner.display_name = 'Blair' AND tag.name = @tag
''');
            final parameters = {'tag': restoredName};
            expect(
              (await db.execute(tagState, parameters: parameters)).single,
              [0, 0],
            );

            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  containsPair('points', contains(side.point)),
                ),
              );
            }

            expect(
              await db.execute(
                Sql.named('SELECT id FROM public."user" WHERE id = @peer'),
                parameters: {'peer': peer},
              ),
              isEmpty,
            );
            expect(
              (await db.execute(tagState, parameters: parameters)).single,
              [1, 0],
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [
    (_ledgerBatch, _ledger),
    (_ledger, _ledgerBatch),
  ]) {
    test(
      'sorted_ledger_batch_vs_single_pair with ${first.point} first',
      () async {
        final name = await _nameOf(first, second);
        expect(name, startsWith('sorted_ledger_batch_vs_single_pair: '));
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair('points', [side.point]),
                    containsPair('transactions', [
                      [
                        {'result': 'committed', 'sqlstate': null},
                      ],
                    ]),
                  ),
                ),
              );
            }

            final peers = await db.execute('''
SELECT id FROM public."user"
WHERE display_name IN ('Avery', 'Casey') ORDER BY id
''');
            final batch = first == _ledgerBatch ? 'first' : 'second';
            expect(
              await db.execute('''
SELECT evidence.source_key, evidence.object_user_id, edge.target_w > 0
FROM public.trust_evidence evidence
JOIN public."user" subject ON subject.id = evidence.subject_user_id
JOIN public.user_trust_edge edge
  ON (edge.subject, edge.object) = (evidence.subject_user_id, evidence.object_user_id)
WHERE subject.display_name = 'Blair' AND evidence.source_key LIKE 'lock-gate:%'
'''),
              unorderedEquals([
                ['lock-gate:$batch:batch-first-pair', peers.first.single, true],
                ['lock-gate:first', peers.last.single, true],
                ['lock-gate:second', peers.last.single, true],
              ]),
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [
    (_blockWrite, _ledger),
    (_ledger, _blockWrite),
  ]) {
    test('block_generation_vs_ledger_pair with ${first.path} first', () async {
      final name = await _nameOf(first, second);
      expect(name, startsWith('block_generation_vs_ledger_pair: '));
      await _withFixture(
        ['matrix', '--scenario=$name', '--pause-before=run'],
        (db, _, resume) async {
          expect(
            (await db.execute('''
SELECT
  NOT EXISTS (SELECT FROM public.user_block),
  NOT EXISTS (SELECT FROM public.vote_user WHERE from_existing_invite)
''')).single,
            [true, true],
            reason: 'A fresh direct block reaches the hook before projecting',
          );
          final row = scenarios(await resume()).single;
          expect(_recordedOutcomes(row), [
            'success',
            'success',
          ], reason: '$row');
          for (final (role, side) in [('first', first), ('second', second)]) {
            expect(
              row[role],
              containsPair(
                'call',
                allOf(
                  containsPair(
                    'points',
                    containsAll([
                      if (side == _blockWrite) LockStepHook.blockAfterCleanup,
                      side.point,
                    ]),
                  ),
                  containsPair('transactions', [
                    [
                      {'result': 'committed', 'sqlstate': null},
                    ],
                  ]),
                ),
              ),
            );
          }
          expect(
            (await db.execute('''
SELECT blocker.display_name, blocked.display_name
FROM public.user_block block
JOIN public.trust_evidence evidence ON evidence.subject_user_id = block.blocker_id
  AND evidence.object_user_id = block.blocked_id
JOIN public."user" blocker ON blocker.id = block.blocker_id
JOIN public."user" blocked ON blocked.id = block.blocked_id
WHERE block.origin_id = block.blocked_id
  AND evidence.source_key IN ('lock-gate:first', 'lock-gate:second')
''')).single,
            ['Blair', 'Casey'],
            reason:
                'The direct block and ledger evidence committed for the same pair',
          );
        },
      );
    });
  }

  for (final (first, second) in [
    (_unmergeVote, _ledger),
    (_ledger, _unmergeVote),
  ]) {
    test(
      'invite_unmerge_generation_vs_ledger_pair with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(name, startsWith('invite_unmerge_generation_vs_ledger_pair: '));
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final before = (await db.execute('''
SELECT m.id, m.owner_id, m.user_id
FROM public.phantom_merge m
JOIN public.phantom p ON p.current_merge_id = m.id
JOIN public.vote_user v ON v.subject = m.owner_id AND v.object = m.user_id
WHERE m.origin = 2 AND v.from_existing_invite
''')).single;
            final [id, owner, peer] = before;
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair('points', [
                      if (side == _unmergeVote)
                        LockStepHook.unmergeAfterCurrentMerge,
                      side.point,
                    ]),
                    containsPair('transactions', [
                      [
                        {'result': 'committed', 'sqlstate': null},
                      ],
                    ]),
                  ),
                ),
              );
            }
            expect(
              (await db.execute(
                Sql.named('''
SELECT m.undone_at IS NOT NULL, p.current_merge_id IS NULL,
       NOT EXISTS (SELECT FROM public.vote_user WHERE subject = @owner AND object = @peer),
       EXISTS (
         SELECT FROM public.trust_evidence
         WHERE subject_user_id = @owner AND object_user_id = @peer
           AND source_key = @source
       )
FROM public.phantom_merge m JOIN public.phantom p ON p.id = m.phantom_id
WHERE m.id = @id
'''),
                parameters: {
                  'id': id,
                  'owner': owner,
                  'peer': peer,
                  'source': first == _ledger
                      ? 'lock-gate:first'
                      : 'lock-gate:second',
                },
              )).single,
              [true, true, true, true],
            );
          },
        );
      },
    );
  }

  for (final (first, second) in [
    (_pendingDelivery, _eraseRecipient),
    (_eraseRecipient, _pendingDelivery),
  ]) {
    test(
      'recipient_erasure_vs_locked_pending_delivery with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(
          name,
          startsWith('recipient_erasure_vs_locked_pending_delivery: '),
        );
        final deliveryFirst = first == _pendingDelivery;
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final before = (await db.execute('''
SELECT f.id, m.id, u.id, b.user_id <> u.id,
       NOT EXISTS (SELECT 1 FROM public.beacon owned WHERE owned.user_id = u.id)
FROM public.phantom_pending_forward f
JOIN public.phantom p ON p.id = f.phantom_id
JOIN public.phantom_merge m ON m.id = f.merge_id AND m.id = p.current_merge_id
JOIN public."user" u ON u.id = f.recipient_id AND u.id = m.user_id
JOIN public.beacon b ON b.id = f.beacon_id
WHERE f.state = 'claimed' AND u.display_name = 'Casey'
''')).single;
            expect(before.skip(3), [true, true]);

            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            final deliveryRole = deliveryFirst ? 'first' : 'second';
            final erasureRole = deliveryFirst ? 'second' : 'first';
            for (final (role, points) in [
              (
                deliveryRole,
                [
                  LockStepHook.deliveryAfterPostLock,
                  if (deliveryFirst) LockStepHook.deliveryBeforeForwardInsert,
                ],
              ),
              (
                erasureRole,
                [
                  LockStepHook.erasureAfterHierarchy,
                  LockStepHook.erasureAfterUserDeleteLock,
                ],
              ),
            ]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair('points', points),
                    containsPair('transactions', [
                      [
                        {'result': 'committed', 'sqlstate': null},
                      ],
                    ]),
                  ),
                ),
                reason: '$row',
              );
            }
            final after = await db.execute(
              Sql.named('''
SELECT f.state, f.recipient_id, f.merge_id, f.forward_edge_id,
       p.current_merge_id, u.id, m.id,
       EXISTS (
         SELECT 1 FROM public.beacon_forward_edge edge
         WHERE edge.beacon_id = f.beacon_id AND edge.recipient_id = @recipient
       )
FROM public.phantom_pending_forward f
JOIN public.phantom p ON p.id = f.phantom_id
LEFT JOIN public."user" u ON u.id = @recipient
LEFT JOIN public.phantom_merge m ON m.id = @merge
WHERE f.id = @claim
'''),
              parameters: {
                'claim': before[0],
                'merge': before[1],
                'recipient': before[2],
              },
            );
            final expectedState = deliveryFirst ? 'delivered' : 'claimed';
            expect(after.single, [
              expectedState,
              null,
              null,
              null,
              null,
              null,
              null,
              false,
            ]);
          },
        );
      },
    );
  }

  for (final (first, second) in [(_engagement, _vote), (_vote, _engagement)]) {
    test(
      'delivery_engagement_vs_sender_vote with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(name, startsWith('delivery_engagement_vs_sender_vote: '));
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            Future<Result> state() => db.execute('''
SELECT inbound.contact_resolved_at IS NOT NULL,
       evidence.kind,
       outgoing.id IS NOT NULL,
       vote.amount
FROM public.beacon_forward_edge inbound
JOIN public.beacon request ON request.id = inbound.beacon_id
JOIN public."user" sender ON sender.id = inbound.recipient_id
JOIN public."user" contact ON contact.id = inbound.sender_id
JOIN public."user" recipient ON recipient.display_name = 'Casey'
LEFT JOIN public.beacon_forward_edge outgoing
  ON outgoing.beacon_id = request.id AND outgoing.sender_id = sender.id
  AND outgoing.recipient_id = recipient.id
LEFT JOIN public.trust_evidence evidence
  ON evidence.subject_user_id = sender.id AND evidence.object_user_id = contact.id
  AND evidence.source_key = 'contact:' || inbound.id || ':engaged'
LEFT JOIN public.vote_user vote ON vote.subject = sender.id AND vote.object = contact.id
WHERE request.title = 'Shared Request' AND sender.display_name = 'Blair'
  AND contact.display_name = 'Avery' AND inbound.contact_deadline_at IS NOT NULL
''');
            expect((await state()).single, [false, null, false, null]);
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair('points', [
                      if (side == _engagement) ...[
                        LockStepHook.deliveryAfterPostLock,
                        LockStepHook.deliveryBeforeForwardInsert,
                      ],
                      side.point,
                    ]),
                    containsPair('transactions', [
                      [
                        {'result': 'committed', 'sqlstate': null},
                      ],
                    ]),
                  ),
                ),
              );
            }
            expect((await state()).single, [true, 6, true, 1]);
          },
        );
      },
    );
  }

  for (final (first, second) in [
    (_signupForward, _voteCounter),
    (_voteCounter, _signupForward),
  ]) {
    test(
      'signup_engagement_generation_vs_inviter_counter with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(
          name,
          startsWith('signup_engagement_generation_vs_inviter_counter: '),
        );
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            Future<Result> state() => db.execute('''
SELECT inbound.contact_resolved_at IS NOT NULL,
       evidence.kind, outgoing.id IS NOT NULL,
       inviter_vote.amount, joiner_vote.amount, concurrent_vote.amount
FROM public.beacon_forward_edge inbound
JOIN public.beacon request ON request.id = inbound.beacon_id
JOIN public."user" inviter ON inviter.id = inbound.recipient_id
JOIN public."user" contact ON contact.id = inbound.sender_id
JOIN public."user" peer ON peer.display_name = 'Casey'
JOIN public.invitation invite ON invite.beacon_id = request.id
  AND invite.user_id = inviter.id AND invite.parent_forward_edge_id = inbound.id
LEFT JOIN public.beacon_forward_edge outgoing
  ON outgoing.beacon_id = request.id AND outgoing.sender_id = inviter.id
  AND outgoing.recipient_id = invite.invited_id
LEFT JOIN public.trust_evidence evidence
  ON evidence.source_key = 'contact:' || inbound.id || ':engaged'
LEFT JOIN public.vote_user inviter_vote
  ON inviter_vote.subject = inviter.id AND inviter_vote.object = invite.invited_id
LEFT JOIN public.vote_user joiner_vote
  ON joiner_vote.subject = invite.invited_id AND joiner_vote.object = inviter.id
LEFT JOIN public.vote_user concurrent_vote
  ON concurrent_vote.subject = inviter.id AND concurrent_vote.object = peer.id
WHERE request.title = 'Shared Request' AND inviter.display_name = 'Blair'
  AND contact.display_name = 'Avery' AND inbound.contact_deadline_at IS NOT NULL
''');
            expect((await state()).single, [
              false,
              null,
              false,
              null,
              null,
              null,
            ]);
            final row = scenarios(await resume()).single;
            expect(_recordedOutcomes(row), [
              'success',
              'success',
            ], reason: '$row');
            for (final (role, side) in [('first', first), ('second', second)]) {
              expect(
                row[role],
                containsPair(
                  'call',
                  allOf(
                    containsPair('points', contains(side.point)),
                    containsPair('transactions', [
                      [
                        {'result': 'committed', 'sqlstate': null},
                      ],
                    ]),
                  ),
                ),
              );
            }
            expect((await state()).single, [true, 6, true, 1, 1, 1]);
          },
        );
      },
    );
  }

  for (final (first, second) in [(_vote, _ledger), (_ledger, _vote)]) {
    test('vote_generation_vs_ledger_pair with ${first.path} first', () async {
      final name = await _nameOf(first, second);
      expect(name, startsWith('vote_generation_vs_ledger_pair: '));
      await _withFixture(
        ['matrix', '--scenario=$name', '--pause-before=run'],
        (db, _, resume) async {
          expect(
            (await db.execute('''
SELECT vote.amount FROM public.vote_user vote
JOIN public."user" subject ON subject.id = vote.subject
JOIN public."user" object ON object.id = vote.object
WHERE subject.display_name = 'Blair' AND object.display_name = 'Casey'
''')).singleOrNull?.single,
            isNot(1),
            reason: 'The vote must change inside the caller transaction',
          );
          final row = scenarios(await resume()).single;
          expect(_recordedOutcomes(row), [
            'success',
            'success',
          ], reason: '$row');
          for (final (role, side) in [('first', first), ('second', second)]) {
            expect(
              row[role],
              containsPair(
                'call',
                allOf(
                  containsPair('points', contains(side.point)),
                  containsPair('transactions', [
                    [
                      {'result': 'committed', 'sqlstate': null},
                    ],
                  ]),
                ),
              ),
            );
          }
          expect(
            (await db.execute('''
SELECT vote.amount
FROM public.trust_evidence evidence
JOIN public.vote_user vote ON vote.subject = evidence.subject_user_id
  AND vote.object = evidence.object_user_id
WHERE evidence.source_key IN ('lock-gate:first', 'lock-gate:second')
''')).single.single,
            1,
            reason: 'The vote and ledger evidence committed for the same pair',
          );
        },
      );
    });
  }

  for (final (first, second) in [
    (_reciprocal, _ledger),
    (_ledger, _reciprocal),
  ]) {
    test(
      'invite_accept_two_consecutive_pair_deadlocks with ${first.path} first',
      () async {
        final name = await _nameOf(first, second);
        expect(
          name,
          startsWith('invite_accept_two_consecutive_pair_deadlocks: '),
        );
        await _withFixture(
          ['matrix', '--scenario=$name', '--pause-before=run'],
          (db, _, resume) async {
            final invitation = (await db.execute('''
SELECT i.id, issuer.id, invitee.id
FROM public.invitation i
JOIN public."user" issuer ON issuer.id = i.user_id
CROSS JOIN public."user" invitee
WHERE issuer.display_name = 'Blair' AND invitee.display_name = 'Casey'
  AND i.invited_id IS NULL AND i.phantom_id IS NULL AND i.beacon_id IS NULL
''')).single;
            await db.execute('CREATE SEQUENCE public.matrix_invite_attempt');
            await db.execute(r'''
CREATE FUNCTION public.matrix_retry_invite_once() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF nextval('public.matrix_invite_attempt') = 1 THEN
    RAISE EXCEPTION 'fixture serialization failure' USING ERRCODE = '40001';
  END IF;
  RETURN NEW;
END;
$$
''');
            await db.execute('''
CREATE CONSTRAINT TRIGGER matrix_retry_invite_once
AFTER UPDATE ON public.invitation DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW WHEN (OLD.invited_id IS NULL AND NEW.invited_id IS NOT NULL)
EXECUTE FUNCTION public.matrix_retry_invite_once()
''');

            final row = scenarios(await resume()).single;
            final acceptFirst = first == _reciprocal;
            const commit = {'result': 'committed', 'sqlstate': null};
            expect(
              _recordedOutcomes(row),
              acceptFirst ? ['retried', 'success'] : ['success', 'retried'],
              reason: '$row',
            );
            expect(
              row[acceptFirst ? 'first' : 'second'],
              containsPair(
                'call',
                allOf(
                  containsPair('points', [
                    LockStepHook.acceptAfterClaim,
                    _reciprocal.point,
                  ]),
                  containsPair('transactions', [
                    [
                      {'result': 'rolled back', 'sqlstate': '40001'},
                      commit,
                    ],
                  ]),
                ),
              ),
            );
            expect(
              row[acceptFirst ? 'second' : 'first'],
              containsPair(
                'call',
                allOf(
                  containsPair('points', [LockStepHook.ledgerAfterPair]),
                  containsPair('transactions', [
                    [commit],
                    [commit],
                  ]),
                ),
              ),
            );

            final [id, issuer, invitee] = invitation;
            final users = {'issuer': issuer, 'invitee': invitee};
            expect(
              (await db.execute(
                Sql.named(
                  'SELECT invited_id, accepted_at IS NOT NULL FROM public.invitation WHERE id = @id',
                ),
                parameters: {'id': id},
              )).single,
              [invitee, true],
            );
            expect(
              await db.execute(
                Sql.named('''
SELECT subject, object, amount, from_existing_invite
FROM public.vote_user
WHERE (subject, object) IN ((@issuer, @invitee), (@invitee, @issuer))
'''),
                parameters: users,
              ),
              unorderedEquals([
                [issuer, invitee, 1, true],
                [invitee, issuer, 1, true],
              ]),
            );
            final pair = [issuer, invitee].whereType<String>().toList()..sort();
            expect(
              await db.execute('''
SELECT source_key, subject_user_id, object_user_id
FROM public.trust_evidence
WHERE source_key IN ('lock-gate:invite-ledger-1', 'lock-gate:invite-ledger-2')
'''),
              unorderedEquals([
                ['lock-gate:invite-ledger-1', ...pair],
                ['lock-gate:invite-ledger-2', ...pair],
              ]),
            );
          },
        );
      },
    );
  }

  test(
    'matrix reports the first caller held after its scope wait before starting the tag edit',
    () async {
      const name =
          'anchor batch@anchor.afterScopeWait → tag ops@tag.afterScope';
      final row = scenarios(
        readReport(
          await runLockGate(['matrix', '--scenario=$name'], limit: '90s'),
          name,
        ),
      ).single;
      expect(row['name'], name);
      expect(
        interleaving(row),
        (
          first: (
            path: 'anchor batch',
            point: LockStepHook.anchorAfterScopeWait,
          ),
          second: _tag,
        ),
      );
      _expectFirstCheckpointVisit(row);
      _expectFirstHeldAtSecondStart(row);
    },
  );

  for (final (first, second) in [(_accept, _copy), (_reciprocal, _ledger)]) {
    test(
      'matrix rejects a revoked first invitation before reporting its race with ${second.path}',
      () async {
        final name = await _nameOf(first, second);
        _expectRejectedScenario(
          await _runWithInterruptedFirstCaller(name, _revokeInvitations),
          name,
          first.point,
        );
      },
    );
  }

  test(
    'matrix rejects an import cancelled before it acquires its owner scope',
    () async {
      final name = await _nameOf(_import, _anchor);
      _expectRejectedScenario(
        await _runWithInterruptedFirstCaller(name, _interruptImport),
        name,
        _import.point,
      );
    },
  );

  test(
    'matrix rejects a Copy link lookup cancelled before starting a transaction',
    () async {
      final name = await _nameOf(_copy, _tag);
      _expectRejectedScenario(
        await _runWithInterruptedFirstCaller(name, _interruptCopyLink),
        name,
        _copy.point,
      );
    },
  );

  test(
    'matrix reports a paused Copy link transaction when the tag edit starts',
    () async {
      final name = await _nameOf(_copy, _tag);
      final row = scenarios(
        readReport(
          await runLockGate(['matrix', '--scenario=$name'], limit: '90s'),
          name,
        ),
      ).single;
      expect(row['name'], name);
      expect(interleaving(row), (first: _copy, second: _tag));
      _expectFirstHeldAtSecondStart(row);
    },
  );

  test(
    'matrix reports each first caller held before starting its competitor and a named replay agrees',
    () async {
      final full = scenarios(
        readReport(
          await runLockGate(['matrix'], limit: '8m'),
          'matrix',
        ),
      );
      final listed = scenarios(
        readReport(await runLockGate(['matrix', '--list']), 'matrix --list'),
      );
      expect(listed, isNotEmpty);
      expect(
        full.map((row) => (row['name'], interleaving(row))),
        orderedEquals(listed.map((row) => (row['name'], interleaving(row)))),
      );
      full.forEach(_recordedOutcomes);
      await _expectObservedPathPoints(full);
      full
        ..forEach(_expectFirstCheckpointVisit)
        ..forEach(_expectFirstHeldAtSecondStart);
      final original = full.singleWhere(
        (row) => interleaving(row) == (first: _tag, second: _tag),
      );
      final name = original['name']! as String;
      await _withFixture(
        ['matrix', '--scenario=$name', '--pause-before=run'],
        (db, _, resume) async {
          expect(
            await _committedMemberships(db),
            0,
            reason: 'Replay starts on a fresh fixture',
          );
          final replay = scenarios(await resume()).single;
          expect(replay['name'], name);
          expect(interleaving(replay), interleaving(original));
          final outcomes = _recordedOutcomes(replay);
          expect(outcomes, _recordedOutcomes(original));
          expect(outcomes, ['success', 'success']);
          expect(await _committedMemberships(db), greaterThan(0));
        },
      );
    },
  );

  test(
    'blocking and unblocking take the same directed pair lock',
    () async {
      final coverage = await runLockGate(
        ['check'],
        input: {'scenarios': const <List<String>>[]},
      );
      expect(coverage.code, 1, reason: coverage.err);
      final pairs = (jsonDecode(coverage.out) as Map<String, Object?>)['pairs'];
      expect(
        pairs,
        contains(
          allOf(
            containsPair(
              'paths',
              unorderedEquals([_block.path, _unblock.path]),
            ),
            containsPair('sharedResources', contains('pair')),
          ),
        ),
      );
      await _withPausedScenario(_block, _unblock, (db, _, run) async {
        await installAdvisoryKeyProbe(db);
        await _installBlockPairProbe(db);
        expect(await run(), ['success', 'success']);
        final writes = await db.execute('''
SELECT operation, blocker_id, blocked_id, xact_id, has_pair_lock
FROM public.matrix_block_pair_witness ORDER BY sequence_number
''');
        expect(writes, hasLength(2));
        final [block, unblock] = writes;
        expect([block[0], unblock[0]], ['INSERT', 'DELETE']);
        expect(block[1], isNot(block[2]));
        expect((block[1], block[2]), (unblock[1], unblock[2]));
        expect(
          block[3],
          isNot(unblock[3]),
          reason: 'Two committed transactions',
        );
        expect(
          [block[4], unblock[4]],
          [true, true],
          reason: 'Both transactions held the exact pair key',
        );
      });
    },
  );

  test(
    'two invite claims lock the same trust pair and invitation and enqueue the same job key',
    () async {
      await _withPausedScenario(_accept, _accept, (db, _, run) async {
        await installInviteProbe(db, InviteCollision.phantom);
        expect(await run(), ['user-visible error', 'success']);
        await expectClaimAttempts(db, InviteCollision.phantom);
      });
    },
  );

  for (final collision in [InviteCollision.request, InviteCollision.post]) {
    final resource = collision == InviteCollision.request ? 'Request' : 'Post';
    test('two invite claims take the same $resource lock', () async {
      await _withPausedScenario(_accept, _accept, (db, _, run) async {
        await installInviteProbe(db, collision);
        expect(await run(), ['user-visible error', 'success']);
        await expectClaimAttempts(db, collision);
      });
    });
  }

  test(
    'an invitation accept that commits after its server deadlock retry is reported as retried',
    () async {
      await _withPausedScenario(
        _accept,
        _copy,
        (db, _, run) async {
          await installInviteProbe(
            db,
            InviteCollision.phantom,
            firstFailure: '40P01',
          );
          expect((await run()).first, 'retried');
          await expectClaimAttempts(db, InviteCollision.phantom);
        },
        firstCall: _callWithRollback('40P01'),
      );
    },
  );

  test(
    'a merge worker that persists a caught failure returns without a user-visible error',
    () async {
      await _withPausedScenario(
        _merge,
        _merge,
        (db, _, run) async {
          final job = (await db.execute(
            "SELECT id, phantom_id FROM public.phantom_merge_job WHERE state = 'queued'",
          )).single;
          await db.execute(r'''
CREATE FUNCTION public.matrix_refuse_merge() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'fixture refused merge write' USING ERRCODE = '23514';
END;
$$
''');
          await db.execute('''
CREATE TRIGGER matrix_refuse_merge
BEFORE UPDATE OF merged_user_id ON public.phantom
FOR EACH ROW WHEN (OLD.merged_user_id IS NULL AND NEW.merged_user_id IS NOT NULL)
EXECUTE FUNCTION public.matrix_refuse_merge()
''');
          expect(await run(), ['success', 'success']);
          final deferred = await db.execute(
            Sql.named('''
SELECT j.state, j.attempts, j.last_error, p.merged_user_id
FROM public.phantom_merge_job j JOIN public.phantom p ON p.id = j.phantom_id
WHERE j.id = @job AND p.id = @phantom
'''),
            parameters: {'job': job[0], 'phantom': job[1]},
          );
          expect(deferred.single[0], 'queued');
          expect(deferred.single[1], 1);
          expect(deferred.single[2], contains('fixture refused merge write'));
          expect(deferred.single[3], isNull);
        },
        firstCall: allOf(
          containsPair('completion', 'returned'),
          _callWithRollback('23514'),
        ),
      );
    },
  );

  test(
    'two tag edits target the same owner and person and commit after a lock wait',
    () async {
      await _withPausedScenario(_tag, _tag, (db, _, run) async {
        await _installWaitProbe(db);
        expect(await run(), ['success', 'success']);
        final writes = await _observedWrites(db);
        expect(writes, hasLength(2));
        final [first, second] = writes;
        expect(
          first[0],
          isNot(second[0]),
          reason: 'Two committed transactions',
        );
        expect(first[2], second[2], reason: 'Same owner');
        expect(first[3], hasLength(1));
        expect(first[3], second[3], reason: 'Same person being tagged');
        expect(first[4], isTrue, reason: 'The other edit was already blocked');
        expect(second[4], isFalse);
      });
    },
  );

  test(
    'a tag edit and a suggested tie each hold their shared owner lock when run first',
    () async {
      for (final (first, second) in [(_tag, _tie), (_tie, _tag)]) {
        await _withPausedScenario(first, second, (db, _, run) async {
          await _installWaitProbe(db);
          expect(await run(), ['success', 'success']);
          final writes = await _observedWrites(db);
          expect(writes.map((row) => row[1]), [first.path, second.path]);
          expect(writes.first[2], writes.last[2], reason: 'Same owner');
          final tag = writes.singleWhere((row) => row[1] == _tag.path);
          final tie = writes.singleWhere((row) => row[1] == _tie.path);
          expect(tie[3], contains((tag[3]! as List<Object?>).single));
          expect(
            writes.first[4],
            isTrue,
            reason: '${second.path} waits behind ${first.path}',
          );
        });
      }
    },
  );

  test(
    'a tag edit that commits after a PostgreSQL serialization failure is retried',
    () async {
      await _withPausedScenario(_tag, _tie, (db, _, run) async {
        final before = await _committedMemberships(db);
        await _installTagFault(
          db,
          "RAISE EXCEPTION 'serialization conflict' USING ERRCODE = '40001';",
        );
        final outcomes = await run();
        expect(outcomes.first, 'retried');
        expect(await _attempts(db), 2);
        expect(await _committedMemberships(db), before + 1);
      });
    },
  );

  test(
    'a failed tag edit that escapes to its caller is a user-visible error',
    () async {
      await _withPausedScenario(_tag, _tie, (db, _, run) async {
        final before = await _committedMemberships(db);
        await _installTagFault(
          db,
          "RAISE EXCEPTION 'invalid membership' USING ERRCODE = '23514';",
        );
        final outcomes = await run();
        expect(outcomes.first, 'user-visible error');
        expect(await _attempts(db), 1);
        expect(await _committedMemberships(db), before);
      });
    },
  );

  test(
    'a real PostgreSQL lock timeout is reported for the side that timed out',
    () async {
      await _withPausedScenario(_tag, _tie, (db, database, run) async {
        final before = await _committedMemberships(db);
        await db.execute(
          'CREATE TABLE public.matrix_guard (id integer PRIMARY KEY)',
        );
        await db.execute('INSERT INTO public.matrix_guard VALUES (1)');
        await _installTagFault(db, '''
        PERFORM set_config('lock_timeout', '100ms', true);
        PERFORM id FROM public.matrix_guard WHERE id = 1 FOR UPDATE;
      ''');
        final blocker = await _connect(database);
        try {
          await blocker.runTx((tx) async {
            await tx.execute(
              'SELECT id FROM public.matrix_guard WHERE id = 1 FOR UPDATE',
            );
            final outcomes = await run();
            expect(outcomes.first, 'lock timeout');
          });
        } finally {
          await blocker.close();
        }
        expect(await _attempts(db), 1);
        expect(await _committedMemberships(db), before);
      });
    },
  );
}

/// The usual matrix releases both callers together. Here the second operation
/// must commit before the first gets to take even its hierarchy lock.
final class _OfferTransaction implements PostgresObservation {
  final started = Completer<void>();
  final release = Completer<void>();
  final attempts = <Object?>[];

  @override
  void acquiredBackend(String? pid) {}

  @override
  Future<void> transactionStarted() async {
    if (!started.isCompleted) started.complete();
    await release.future;
  }

  @override
  void transactionEnded(Object? retryGroup, Object? error) =>
      attempts.add(error);
}

Future<void> _raceOffer(
  Connection db,
  String database,
  registry.Scenario scenario, {
  required bool pauseOffer,
  required bool revoke,
}) async {
  final endpoint = CollisionFixtureStore.endpoint(database);
  try {
    await configureSessionDatabaseTestGraph(
      Env(
        environment: 'dev',
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicOrigin: 'http://127.0.0.1:2080',
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        contactMatchHmacKeys: '1:lock-gate-contacts',
        workersCount: 1,
        pgHost: endpoint.host,
        pgPort: endpoint.port,
        pgDatabase: database,
        pgUsername: endpoint.username,
        pgPassword: endpoint.password,
        maxConnectionCount: 4,
        constellationDbMaxConcurrent: 4,
        printEnv: false,
        isDebugModeOn: false,
      ),
    );
    final (first, second, _) = await prepareActions(db, scenario);
    // Read through the independent fixture connection: only committed effects
    // count. Joining the append-only events also detects duplicate admissions.
    Future<List<Object?>> state() async => (await db.execute('''
SELECT e.preapproved_at IS NOT NULL, e.preapproval_consumed_at IS NOT NULL,
       e.preapproval_revoked_at IS NOT NULL, o.status,
       coalesce(p.room_access = ${RoomAccessBits.admitted}, false), a.action
FROM public.beacon b
JOIN public.beacon_forward_edge e ON e.beacon_id = b.id AND e.sender_id = b.user_id
JOIN public."user" u ON u.id = e.recipient_id AND u.display_name = 'Casey'
LEFT JOIN public.beacon_help_offer o ON o.beacon_id = b.id AND o.user_id = u.id
LEFT JOIN public.beacon_participant p ON p.beacon_id = b.id AND p.user_id = u.id
LEFT JOIN public.beacon_help_offer_admission_event a
  ON a.beacon_id = b.id AND a.offer_user_id = u.id
WHERE b.title = 'Shared Request' AND b.parent_beacon_id IS NULL AND e.cancelled_at IS NULL
''')).single.toList();
    expect(await state(), [revoke, false, false, null, false, null]);
    final paused = _OfferTransaction();
    final winner = _OfferTransaction()..release.complete();
    final pending = PostgresObservation.run(paused, first);
    const limit = Duration(seconds: 10);
    try {
      await Future.any([paused.started.future, pending]).timeout(limit);
      expect(paused.started.isCompleted, isTrue);
      expect(paused.attempts, isEmpty);
      await PostgresObservation.run(winner, second).timeout(limit);
      expect(
        paused.attempts,
        isEmpty,
        reason: 'The first transaction is still held',
      );
      if (pauseOffer) {
        expect(await state(), [true, false, revoke, null, false, null]);
      } else {
        expect(await state(), [
          revoke,
          revoke,
          false,
          0,
          revoke,
          revoke ? 1 : null,
        ]);
      }
    } finally {
      paused.release.complete();
      await pending.timeout(limit);
    }
    for (final caller in [paused, winner]) {
      expect(caller.attempts, isNotEmpty);
      expect(
        caller.attempts,
        everyElement(isNull),
        reason: 'No rollback, including a retried 40P01',
      );
    }
    final revokedFirst = revoke && pauseOffer;
    expect(await state(), [
      true,
      !revokedFirst,
      revokedFirst,
      0,
      !revokedFirst,
      revokedFirst ? null : 1,
    ]);
  } finally {
    await getIt.reset();
  }
}
