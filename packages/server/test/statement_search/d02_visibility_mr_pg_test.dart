@Tags(['pg', 'mr', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/statement_visibility_fixture.dart';
import 'statement_contract_fixture.dart' show Json, contract;

const _context = 'statement-visibility';

void main() {
  late StatementVisibilityFixture f;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_VISIBILITY_MR_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_visibility_mr',
      ),
      createPgmer2Extension: true,
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    await _instrumentSets(f.pg);
  });
  setUp(() => f.reset());

  for (final pair in requiredPairs) {
    final (ego, peer) = pair;
    test(
      'only ${label(ego)} seeing ${label(peer)} varies with context on one connection',
      () async {
        // Make only this pair depend on scores. Extra MR paths through the
        // other two pairs could keep it reachable even without a direct edge.
        for (final (left, right) in allPairs) {
          if ((left, right) != pair) await f.trust(left, right);
        }
        final x = 'statement-${label(ego)}${label(peer)}-x';
        final y = 'statement-${label(ego)}${label(peer)}-y';
        await _graph(f.pg, x, [pair]);
        // A real, populated second context, disconnected from the tested pair.
        final rest = actors.where((id) => id != ego && id != peer).toList();
        await _graph(f.pg, y, [(rest.first, rest.last)]);
        await f.expectPairs(x);
        await f.expectPairs(y, except: pair);
        await f.pg.execute('DELETE FROM public.person_visible_set_cache');
        final ab = await f.submit(a, b);
        final db = await f.submit(d, b);
        final batch = [ab, db];
        await f.db.withConnectionScope(() async {
          await f.expectRead(c, batch, batch, context: x);
          await f.expectRead(c, batch, [if (pair != (c, b)) db], context: y);
          await f.expectRead(c, batch, batch, context: x);
        });
      },
    );

    test(
      'a failed MeritRank lookup for ${label(ego)} seeing ${label(peer)} denies bonds but preserves explicit trust',
      () async {
        for (final (left, right) in allPairs.where((other) => other != pair)) {
          await f.trust(left, right);
        }
        await f.bond(ego, peer);
        await _graph(f.pg, _context, [pair]);
        final ab = await f.submit(a, b);
        final control = await f.submit(d, pair == (c, b) ? a : b);
        final batch = [ab, control];
        await f.expectRead(c, batch, batch, context: _context);
        await _withProbe(f, () async {
          await f.db.customStatement("SET tentura_test.mr_down = 'on'");
          try {
            await f.expectRead(c, [ab], [], context: _context);
            expect(
              await _calls(f),
              greaterThan(0),
              reason: 'The raising function must actually run',
            );
            await f.expectRead(c, batch, [control], context: _context);
          } finally {
            await f.db.customStatement('RESET tentura_test.mr_down');
          }
        });
        await f.expectRead(c, batch, batch, context: _context);
      },
    );
  }

  test(
    'publishing a changed score invalidates a warm discovery read for the same viewer and context',
    () async {
      // Only B -> A relies on scores. The D statement remains an explicit
      // control. Neither blocks nor trust generation changes between reads.
      const scorePair = (b, a);
      for (final (left, right) in allPairs.where((pair) => pair != scorePair)) {
        await f.trust(left, right);
      }
      const context = 'statement-score-publication';
      final publish = await _graph(f.pg, context, [scorePair]);
      final ab = await f.submit(a, b);
      final db = await f.submit(d, b);
      final batch = [ab, db];
      Future<int> epoch() async =>
          (await f.pg.execute(
                'SELECT epoch FROM public.mr_publish_epoch WHERE id',
              )).single.single!
              as int;
      await f.db.withConnectionScope(() async {
        await f.expectPairs(context);
        await f.expectRead(c, batch, batch, context: context);
        final warm = await epoch();
        await publish(enabled: false);
        expect(await epoch(), greaterThan(warm));
        await f.expectRead(c, batch, [db], context: context);
        await f.expectPairs(context, except: scorePair);
        await publish(enabled: true);
        await f.expectRead(c, batch, batch, context: context);
      });
    },
  );

  group('score-only visibility', () {
    setUp(() async {
      await _graph(f.pg, _context, allPairs);
      await f.expectPairs(_context);
    });
    registerStatementRevocations(
      () => f,
      context: _context,
      verifyStaleScores: (deleted) async {
        final survivor = deleted == c ? d : c;
        final stale = await f.pg.execute('''
SELECT 1 FROM public.mr_mutual_scores('$survivor', '$_context')
WHERE (src = '$deleted' OR dst = '$deleted')
  AND score_value_of_src > 0 AND score_value_of_dst > 0
''');
        expect(
          stale,
          isNotEmpty,
          reason: 'Deletion must be tested with live stale scores',
        );
      },
    );

    test(
      'the subject and seeker each authorize under their own identity in the requested context',
      () async {
        final ab = await f.submit(a, b);
        await _withProbe(f, () async {
          final work = await _measure(f, [ab]);
          expect(work.egos, containsAll([(b, _context), (c, _context)]));
        });
      },
    );
  });

  for (final explicit in [false, true]) {
    final source = explicit ? 'reciprocal explicit trust' : 'MeritRank';
    test(
      '$source: one and 2000 approvals use equal bounded SQL trips, no repeated visibility work and no score writes',
      () async {
        final policy = contract('policy');
        int limit(String key) => (policy[key]! as Json)['value']! as int;
        final accounts = limit('pilotAccounts');
        final cap = limit('pilotStatements');
        final budget = limit('sqlBudget');
        expect((accounts, cap, budget), (50, 2000, 8));
        final extras = [
          for (var i = actors.length; i < accounts; i++)
            'UstPilot${i.toString().padLeft(5, '0')}',
        ];
        await f.insertUsers(extras);
        final peers = [a, b, d, ...extras];
        // Repeat the same finite author/subject ring and viewer spokes so
        // duplicate work is observable even when explicit trust bypasses MR.
        final ring = [
          for (final (i, id) in peers.indexed)
            (id, peers[(i + 1) % peers.length]),
        ];
        final pairs = [...ring, for (final id in peers) (c, id)];
        if (explicit) {
          final votes = [
            for (final (u, v) in pairs) "('$u','$v',1),('$v','$u',1)",
          ];
          await f.pg.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES ${votes.join(',')}
''');
        } else {
          await _graph(f.pg, _context, pairs, floor: true);
          // Nonempty sentinels in both scoring inputs, not reciprocal trust.
          await f.pg.execute(
            "INSERT INTO public.vote_user (subject, object, amount) VALUES ('$d', '$c', 1)",
          );
        }
        await f.pg.execute('''
INSERT INTO public.user_trust_edge (subject, object, trust_w, wall_d, target_w)
VALUES ('$d', '$c', 1, 0, 1) ON CONFLICT (subject, object) DO NOTHING
''');
        final batch = [
          for (var i = 0; i < cap; i++)
            (
              revisionId: 'R${i.toString().padLeft(12, '0')}',
              authorId: ring[i % ring.length].$1,
              subjectId: ring[i % ring.length].$2,
            ),
        ];
        await _seedApproved(f.pg, [batch.first]);
        await _withProbe(f, () async {
          final before = await scoreState(f.pg);
          final one = await _measure(f, [batch.first]);
          expect(await scoreState(f.pg), before);
          await _seedApproved(f.pg, batch.skip(1));
          final full = await _measure(f, batch);
          expect(await scoreState(f.pg), before);
          for (final work in [one, full]) {
            expect(work.egos.length, lessThanOrEqualTo(accounts));
            expect(
              work.egos.map((key) => key.$2),
              everyElement(_context),
            );
            expect(
              work.egos.toSet(),
              hasLength(work.egos.length),
              reason: 'Visible sets are computed at most once per ego/context',
            );
          }
          expect(one.trips, inInclusiveRange(1, budget));
          expect(full.trips, one.trips);
        });
      },
    );
  }
}

/// Publish only fixture edges to the shared MR service. As in the Field
/// priority suite, stabilize the large star against finite random walks.
Future<Future<void> Function({required bool enabled})> _graph(
  Connection pg,
  String context,
  List<(String, String)> pairs, {
  bool floor = false,
}) async {
  final edges = [
    for (final (u, v) in pairs) "('$u','$v'),('$v','$u')",
  ].join(',');
  Future<void> put({required bool enabled}) async {
    final operation = enabled
        ? "mr_put_edge(src, dst, 0.75::double precision, '$context', 0)"
        : "mr_delete_edge(src, dst, '$context'::text)";
    await pg.execute('SELECT $operation FROM (VALUES $edges) e(src,dst)');
    if (floor) {
      await pg.execute('''
SELECT mr_set_zero_opinion(id, ${enabled ? 1 : 0}::double precision, '$context')
FROM (SELECT DISTINCT src AS id FROM (VALUES $edges) e(src,dst)) nodes
''');
    }
    await pg.execute('SELECT mr_sync(5000)');
    // Like TrustPublishRepository, publish the cache stamp after sync.
    await pg.execute('SELECT public.mr_bump_publish_epoch()');
  }

  addTearDown(() => put(enabled: false));
  await put(enabled: true);
  return put;
}

Future<void> _instrumentSets(Connection pg) async {
  await pg.execute('''
ALTER FUNCTION public.person_reciprocal_explicit_trust(text, text)
RENAME TO statement_original_trust
''');
  await pg.execute(r'''
CREATE FUNCTION public.person_reciprocal_explicit_trust(a_id text, b_id text)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  IF current_setting('tentura_test.measure_sets', true) = 'on' THEN
    PERFORM nextval('pg_temp.trust_calls');
  END IF;
  RETURN public.statement_original_trust(a_id, b_id);
END $$
''');
  await pg.execute('''
ALTER FUNCTION public.person_visible_peers_symmetric(text, text)
RENAME TO statement_original_peers
''');
  await pg.execute(r'''
CREATE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE plpgsql AS $$
BEGIN
  IF current_setting('tentura_test.measure_sets', true) = 'on' THEN
    PERFORM nextval('pg_temp.statement_calls');
    IF current_setting('tentura_test.mr_down', true) = 'on' THEN
      RAISE EXCEPTION 'MeritRank unavailable';
    END IF;
    INSERT INTO pg_temp.statement_egos VALUES (viewer_id, ctx);
  END IF;
  RETURN QUERY SELECT s.peer_id FROM public.statement_original_peers(viewer_id, ctx) s;
END $$
''');
}

/// Session-local instruments also work in read-only transactions; nextval
/// survives the exception handler's subtransaction rollback during outages.
Future<void> _withProbe(
  StatementVisibilityFixture f,
  Future<void> Function() body,
) => f.db.withConnectionScope(() async {
  await f.pg.execute('DELETE FROM public.person_visible_set_cache');
  await f.db.customStatement('CREATE TEMP SEQUENCE statement_calls');
  await f.db.customStatement(
    'CREATE TEMP SEQUENCE trust_calls',
  );
  await f.db.customStatement(
    'CREATE TEMP TABLE statement_egos (ego text, context text)',
  );
  await f.db.customStatement("SET tentura_test.measure_sets = 'on'");
  try {
    await body();
  } finally {
    await f.db.customStatement('RESET tentura_test.measure_sets');
    await f.db.customStatement(
      'DROP TABLE pg_temp.statement_egos',
    );
    await f.db.customStatement(
      'DROP SEQUENCE pg_temp.statement_calls, pg_temp.trust_calls',
    );
  }
});

Future<int> _calls(StatementVisibilityFixture f) async {
  final row = await f.db.customSelect('''
SELECT (CASE WHEN is_called THEN last_value ELSE 0 END)::int AS calls
FROM pg_temp.statement_calls
''').getSingle();
  return row.read<int>('calls');
}

Future<({int trips, List<(String, String)> egos})> _measure(
  StatementVisibilityFixture f,
  List<Candidate> batch,
) async {
  await f.pg.execute('DELETE FROM public.person_visible_set_cache');
  await f.db.customStatement('DELETE FROM pg_temp.statement_egos');
  await f.db.customStatement(
    "SELECT setval('pg_temp.statement_calls', 1, false), setval('pg_temp.trust_calls', 1, false)",
  );
  f.counter.reset();
  final results = await f.read(c, batch, context: _context);
  final trips = f.counter.count;
  final calls = await _calls(f);
  // Diagnostic only: a set-based trust join can bypass point checks.
  final trustCalls = await f.db.customSelect('''
SELECT (CASE WHEN is_called THEN last_value ELSE 0 END)::int AS calls
FROM pg_temp.trust_calls
''').getSingle();
  print(
    'approvals=${batch.length} sqlRoundTrips=$trips visibleSetComputations=$calls trustPairLookups=${trustCalls.read<int>('calls')}',
  );
  final rows = await f.db
      .customSelect('SELECT ego, context FROM pg_temp.statement_egos')
      .get();
  expect(rows, hasLength(calls));
  expect(results, hasLength(batch.length));
  expect(
    results.map((r) => r.revisionId).toSet(),
    batch.map((r) => r.revisionId).toSet(),
  );
  return (
    trips: trips,
    egos: [
      for (final row in rows)
        (row.read<String>('ego'), row.read<String>('context')),
    ],
  );
}

/// Bulk seed outside the counter: the deferred current pointer and both
/// composite foreign keys still apply to every approval.
Future<void> _seedApproved(Connection pg, Iterable<Candidate> rows) async {
  final values = rows
      .map(
        (r) =>
            "('S${r.revisionId.substring(1)}','${r.authorId}','${r.subjectId}','${r.revisionId}')",
      )
      .join(',');
  await pg.execute('''
WITH inserted AS (
  INSERT INTO public.attributed_statement (id, author_id, subject_id, current_revision_id)
  VALUES $values RETURNING *
), revisions AS (
  INSERT INTO public.statement_revision (id, statement_id, author_id, submission_key, revision_number, body)
  SELECT current_revision_id, id, author_id, id, 1, 'Database help' FROM inserted
  RETURNING statement_id, id
)
INSERT INTO public.statement_decision (statement_id, revision_id, decision)
SELECT statement_id, id, 'approved' FROM revisions
''');
}
