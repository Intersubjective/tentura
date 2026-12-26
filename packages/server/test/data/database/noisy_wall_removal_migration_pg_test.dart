@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';

/// Upgrading from the last schema whose projection built noisy walls lifts
/// every one of them, and only them. The second group pins what the projection
/// keeps doing for edge timestamps and the publish queue.
const _ann = 'Unoisyrm0ann01';
const _ben = 'Unoisyrm0ben01';
const _cat = 'Unoisyrm0cat01';
const _dan = 'Unoisyrm0dan01';
const _eve = 'Unoisyrm0eve01';
const _allIds = [_ann, _ben, _cat, _dan, _eve];

const _kindHelped = 2;
const _kindNoisy = 7;

const _oldTimestamp = '2026-01-01T00:00:00Z';

typedef _Pair = (String, String);

Future<void> main() async {
  final upgradeTarget = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_NOISY_WALL_REMOVAL_MIGRATION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_noisy_wall_rm_mig',
  );
  final headTarget = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_NOISY_WALL_REMOVAL_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_noisy_wall_rm',
  );
  final pgSkip = await pgSkipReason(upgradeTarget);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('upgrade from 0424', () {
    late DisposablePgWriterSession session;

    // Unblocked walls. Subjects and objects interleave, and the rows are
    // created in reverse, so only an explicit order visits them sorted.
    const publishedWithoutTrust = [(_ann, _dan), (_ben, _cat), (_cat, _ann)];
    const publishedWithTrust = [(_ann, _ben), (_ben, _eve)];
    const neverPublished = (_ann, _cat);
    const blockedNoisy = (_ann, _eve);
    const walled = [
      ...publishedWithoutTrust,
      ...publishedWithTrust,
      neverPublished,
      blockedNoisy,
    ];

    // Rows without a wall. Projecting any of these would change it: each
    // stored target is out of date with the pair's evidence.
    const staleTrusted = (_dan, _ann);
    const staleZero = (_ben, _dan);
    const plainBan = (_cat, _eve);
    const wallFree = [staleTrusted, staleZero, plainBan];

    late Map<_Pair, Map<String, dynamic>> before;
    late Map<_Pair, Map<String, dynamic>> after;
    late Set<_Pair> queued;
    late List<_Pair> visited;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: upgradeTarget,
        lastInclusiveVersion: '0424',
      );
      final w = session.writer;
      await _insertUsers(w);
      await w.execute(
        "UPDATE public.trust_config SET value = 'true' "
        "WHERE key = 'noisy_wall_enabled'",
      );

      for (final pair in walled) {
        await _insertEvidence(w, pair, kind: _kindNoisy, count: 10);
      }
      for (final pair in publishedWithTrust) {
        await _insertEvidence(w, pair, kind: _kindHelped, ageDays: 181);
      }
      await _block(w, blockedNoisy);
      await _block(w, plainBan);
      // Built by the projection of that schema, not by hand.
      for (final pair in _sorted([...walled, plainBan]).reversed) {
        await _project(w, pair);
      }
      await w.execute(
        'UPDATE public.user_trust_edge SET prev_sent_weight = target_w '
        "WHERE NOT (subject = '${neverPublished.$1}' "
        "AND object = '${neverPublished.$2}')",
      );
      await _insertEdge(w, staleTrusted, target: 0.2, prev: 0.2);
      await _insertEvidence(w, staleTrusted, kind: _kindHelped);
      await _insertEdge(w, staleZero, target: 0, prev: -0.3);
      await w.execute(
        'UPDATE public.user_trust_edge '
        "SET created_at = '$_oldTimestamp', updated_at = '$_oldTimestamp'",
      );
      await w.execute('DELETE FROM public.trust_publish_queue');
      before = await _edges(w);

      await w.execute('''
CREATE TABLE public.test_edge_visit (
  seq bigint GENERATED ALWAYS AS IDENTITY, subject text, object text)
''');
      await w.execute(r'''
CREATE FUNCTION public.test_log_edge_visit() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.test_edge_visit (subject, object)
  VALUES (OLD.subject, OLD.object);
  RETURN NULL;
END;
$$
''');
      await w.execute('''
CREATE TRIGGER test_log_edge_visit AFTER UPDATE OR DELETE
  ON public.user_trust_edge
  FOR EACH ROW EXECUTE FUNCTION public.test_log_edge_visit()
''');

      await migrateDbSchema(w);

      after = await _edges(w);
      queued = await _queue(w);
      visited = [
        for (final r in await w.execute(
          'SELECT subject, object FROM public.test_edge_visit '
          'GROUP BY subject, object ORDER BY min(seq)',
        ))
          (r[0]! as String, r[1]! as String),
      ];
    });

    tearDownAll(() async => tearDownDisposablePgWriter(session: session));

    /// Guards the fixture: the old schema really had these walls.
    void expectWalledBefore(_Pair pair, {double target = -0.6}) {
      expect(before[pair]!['wall_d'], 0.6, reason: '$pair');
      expect(before[pair]!['target_w'], target, reason: '$pair');
    }

    test('no noisy wall and no negative weight without a ban remains', () {
      walled.where((p) => p != blockedNoisy).forEach(expectWalledBefore);
      expect(
        [
          for (final e in after.entries)
            if (e.value['wall_d'] != 0) e.key,
        ],
        isEmpty,
      );
      expect(
        {
          for (final e in after.entries)
            if ((e.value['target_w'] as num) < 0) e.key,
        },
        {blockedNoisy, plainBan},
      );
    });

    for (final pair in publishedWithoutTrust) {
      test(
        'published wall ${pair.$1} -> ${pair.$2} without trust goes to 0 and '
        'waits for publication',
        () {
          expectWalledBefore(pair);
          expect(before[pair]!['prev_sent_weight'], -0.6);
          expect(after[pair]!['target_w'], 0);
          expect(after[pair]!['prev_sent_weight'], -0.6);
          expect(after[pair]!['created_at'], before[pair]!['created_at']);
          expect(queued, contains(pair));
        },
      );
    }

    for (final pair in publishedWithTrust) {
      test(
        'published wall ${pair.$1} -> ${pair.$2} over dormant trust returns '
        'to that trust and waits for publication',
        () {
          expectWalledBefore(pair);
          final edge = after[pair]!;
          expect(edge['target_w'], greaterThan(0.3));
          expect(
            edge['target_w'],
            closeTo(before[pair]!['trust_w'] as num, 1e-4),
          );
          expect(edge['target_w'], edge['trust_w']);
          expect(edge['prev_sent_weight'], -0.6);
          expect(
            edge['created_at'],
            edge['updated_at'],
            reason: 'trust became positive again at the upgrade',
          );
          expect(queued, contains(pair));
        },
      );
    }

    test('a never published wall without trust disappears', () {
      expectWalledBefore(neverPublished);
      expect(before[neverPublished]!['prev_sent_weight'], 0);
      expect(after, isNot(contains(neverPublished)));
    });

    test('a published ban on a noisy pair stays -1 and is not republished', () {
      expectWalledBefore(blockedNoisy, target: -1);
      expect(before[blockedNoisy]!['prev_sent_weight'], -1);
      final edge = after[blockedNoisy]!;
      expect(edge['wall_d'], 0);
      expect(edge['target_w'], -1);
      expect(edge['prev_sent_weight'], -1);
      expect(queued, isNot(contains(blockedNoisy)));
    });

    test(
      'exactly the walled pairs are re-projected, by subject, then object; '
      'every other row stays as it was',
      () {
        expect(visited, _sorted(walled));
        for (final pair in wallFree) {
          expect(before[pair]!['wall_d'], 0, reason: '$pair');
          expect(after[pair], before[pair], reason: '$pair');
          expect(queued, isNot(contains(pair)));
        }
      },
    );

    test('the preference trigger and its functions are gone', () async {
      final triggers = await session.writer.execute(
        'SELECT tgname FROM pg_trigger '
        "WHERE tgrelid = 'public.user_trust_preference'::regclass "
        "AND tgname = 'user_trust_preference_reproject'",
      );
      expect(triggers, isEmpty);
      for (final function in [
        'public.user_trust_preference_reproject()',
        'public.trust_reproject_subject(text)',
      ]) {
        final found = await session.writer.execute(
          "SELECT to_regprocedure('$function')::text",
        );
        expect(found.single.single, isNull, reason: function);
      }
    });
  });

  group('projection at the current schema', () {
    const pair = (_ann, _ben);
    late DisposablePgWriterSession session;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: headTarget);
      await _insertUsers(session.writer);
      await session.writer.execute(
        "UPDATE public.trust_config SET value = '0.1' WHERE key = 'epsilon'",
      );
    });

    tearDown(() async {
      for (final table in [
        'user_block',
        'trust_evidence',
        'user_trust_edge',
        'trust_publish_queue',
      ]) {
        await session.writer.execute('DELETE FROM public.$table');
      }
    });

    tearDownAll(() async => tearDownDisposablePgWriter(session: session));

    for (final oldTarget in [0.0, -0.6]) {
      test(
        'trust turning positive from $oldTarget restarts created_at once',
        () async {
          final w = session.writer;
          await _insertEdge(w, pair, target: oldTarget, prev: -0.6);
          await w.execute(
            "UPDATE public.user_trust_edge SET created_at = '$_oldTimestamp'",
          );
          final old = (await _edges(w))[pair]!['created_at'];
          await _insertEvidence(w, pair, kind: _kindHelped);

          await _project(w, pair);
          final restarted = (await _edges(w))[pair]!;
          expect(restarted['target_w'], greaterThan(0));
          expect(restarted['created_at'], isNot(old));
          expect(restarted['created_at'], restarted['updated_at']);

          await _project(w, pair);
          final again = (await _edges(w))[pair]!;
          expect(again['updated_at'], isNot(restarted['updated_at']));
          expect(again['created_at'], restarted['created_at']);
        },
      );
    }

    // One fresh help projects 0.5.
    for (final (prev, publishes) in [
      (0.41, false),
      (0.59, false),
      (0.39, true),
      (0.61, true),
    ]) {
      test(
        'target 0.5 with $prev sent '
        '${publishes ? 'is queued' : 'is within epsilon: not queued'}',
        () async {
          final w = session.writer;
          await _insertEdge(w, pair, target: prev, prev: prev);
          await _insertEvidence(w, pair, kind: _kindHelped);
          await _project(w, pair);
          expect((await _edges(w))[pair]!['target_w'], closeTo(0.5, 1e-6));
          expect(await _queue(w), publishes ? {pair} : isEmpty);
        },
      );
    }

    test('target 0 with -0.05 sent keeps the row and is queued', () async {
      final w = session.writer;
      await _insertEdge(w, pair, target: -0.05, prev: -0.05);
      await _project(w, pair);
      final edge = (await _edges(w))[pair]!;
      expect(edge['target_w'], 0);
      expect(edge['prev_sent_weight'], -0.05);
      expect(await _queue(w), {pair});
    });

    for (final (prev, publishes) in [(-1.0, false), (-0.95, true)]) {
      test(
        'a ban with $prev sent ${publishes ? 'is' : 'is not'} queued',
        () async {
          final w = session.writer;
          await _insertEdge(w, pair, target: prev, prev: prev);
          await _block(w, pair);
          await w.execute('DELETE FROM public.trust_publish_queue');
          await _project(w, pair);
          expect((await _edges(w))[pair]!['target_w'], -1);
          expect(await _queue(w), publishes ? {pair} : isEmpty);
        },
      );
    }
  });
}

List<_Pair> _sorted(List<_Pair> pairs) => [...pairs]
  ..sort((a, b) {
    final bySubject = a.$1.compareTo(b.$1);
    return bySubject != 0 ? bySubject : a.$2.compareTo(b.$2);
  });

Future<void> _insertUsers(Connection writer) async {
  for (final id in _allIds) {
    await writer.execute(
      'INSERT INTO public."user" (id, display_name, public_key) '
      "VALUES ('$id', '$id', 'pk-$id')",
    );
  }
}

Future<void> _insertEvidence(
  Connection writer,
  _Pair pair, {
  required int kind,
  double count = 1,
  int ageDays = 0,
}) {
  final key = 'noisyrm:${pair.$1}:${pair.$2}:$kind';
  return writer.execute(
    Sql.named('''
INSERT INTO public.trust_evidence (
  id, subject_user_id, object_user_id, kind, count, source_key, occurred_at
) VALUES ('T' || substr(md5(@key), 1, 12), @s, @o, @kind, @count, @key,
          now() - @age::int * interval '1 day')
'''),
    parameters: {
      'key': key,
      's': pair.$1,
      'o': pair.$2,
      'kind': kind,
      'count': count,
      'age': ageDays,
    },
  );
}

Future<void> _insertEdge(
  Connection writer,
  _Pair pair, {
  required double target,
  required double prev,
}) => writer.execute(
  Sql.named('''
INSERT INTO public.user_trust_edge
  (subject, object, trust_w, wall_d, target_w, prev_sent_weight)
VALUES (@s, @o, greatest(@target::float8, 0), 0, @target::float8, @prev::float8)
'''),
  parameters: {'s': pair.$1, 'o': pair.$2, 'target': target, 'prev': prev},
);

Future<void> _block(Connection writer, _Pair pair) => writer.execute(
  'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
  "VALUES ('${pair.$1}', '${pair.$2}', '${pair.$2}')",
);

Future<void> _project(Connection writer, _Pair pair) => writer.execute(
  Sql.named('SELECT public.trust_project_pair(@s, @o)'),
  parameters: {'s': pair.$1, 'o': pair.$2},
);

/// Every stored edge as a whole row, timestamps included.
Future<Map<_Pair, Map<String, dynamic>>> _edges(Connection writer) async => {
  for (final r in await writer.execute(
    'SELECT subject, object, to_jsonb(e) FROM public.user_trust_edge e',
  ))
    (r[0]! as String, r[1]! as String): r[2]! as Map<String, dynamic>,
};

Future<Set<_Pair>> _queue(Connection writer) async => {
  for (final r in await writer.execute(
    'SELECT subject_user_id, object_user_id FROM public.trust_publish_queue',
  ))
    (r[0]! as String, r[1]! as String),
};
