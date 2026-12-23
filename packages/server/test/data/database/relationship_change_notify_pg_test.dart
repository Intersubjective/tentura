@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    show MainDbWorkKind, TenturaDb;
import 'package:tentura_server/data/repository/trust_maintenance_sweep_repository.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_notification_recorder.dart';
import '../../support/pg_test_public_keys.dart';

const _a = 'Urelnotify01';
const _b = 'Urelnotify02';
const _c = 'Urelnotify03';
const _d = 'Urelnotify04';
const _friend = 'Urelnotify05';
const _other = 'Urelnotify06';
const _ab = (_a, _b);
const _cd = (_c, _d);
const _ef = (_friend, _other);
final _originalTimestamp = DateTime.utc(2000);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_RELATIONSHIP_NOTIFY_TEST_DB',
    defaultNamePrefix: 'tentura_test_relationship_notify',
  );
  final skipReason = await pgSkipReason(target);
  late DisposablePgWriterSession session;
  late TenturaDb db;
  late PgNotificationRecorder recorder;

  Future<Result> sql(String statement, [Map<String, Object?>? arguments]) =>
      session.writer.execute(Sql.named(statement), parameters: arguments);

  Future<void> barrier(String token) => sql(
    "SELECT pg_notify('entity_changes', @payload)",
    {
      'payload': jsonEncode({'entity': 'barrier', 'id': token}),
    },
  );

  Future<List<Map<String, dynamic>>> takeRelationships() async {
    await recorder.flush(sendBarrier: barrier);
    final events = recorder.messages
        .where((message) => message['entity'] == 'relationship')
        .toList();
    recorder.messages.clear();
    return events;
  }

  Future<void> seedEdge(
    (String, String) pair, {
    required double target,
    required double published,
  }) => sql(
    '''
INSERT INTO public.user_trust_edge
  (subject, object, trust_w, target_w, prev_sent_weight, created_at, updated_at)
VALUES (@s, @o, greatest(@target::float8, 0), @target, @published, @old, @old)
''',
    {
      's': pair.$1,
      'o': pair.$2,
      'target': target,
      'published': published,
      'old': _originalTimestamp,
    },
  );

  Future<void> seedHelpedEvidence((String, String) pair) => sql(
    '''
INSERT INTO public.trust_evidence
  (id, source_key, subject_user_id, object_user_id, kind, count)
VALUES (@s, @s, @s, @o, 2, 1)
''',
    {'s': pair.$1, 'o': pair.$2},
  );

  Future<void> project() => sql('SELECT public.trust_project_pair(@s, @o)', {
    's': _a,
    'o': _b,
  });

  Future<List<String>> recipients(String a, String b) async =>
      ((await sql('SELECT public.realtime_subject_recipients(ARRAY[@a, @b])', {
                'a': a,
                'b': b,
              })).single.single!
              as List)
          .cast<String>();

  void expectEvent(
    List<Map<String, dynamic>> events,
    String operation,
    List<String> audience,
  ) {
    expect(events, hasLength(1), reason: 'One relationship $operation');
    expect(events.single['event'], operation);
    expect(events.single['id'], _a);
    expect(events.single['user_ids'], unorderedEquals(audience));
  }

  Future<List<(String, String)>> sweep() => TrustMaintenanceSweepRepository(
    db,
  ).projectNextBatch(afterSubject: '', afterObject: '', batchSize: 10);

  group('Relationship realtime hints', () {
    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      db = TenturaDb(target.databaseEnv);
      addTearDown(
        () => tearDownDisposablePgWriter(session: session, drift: db),
      );
      const users = [_a, _b, _c, _d, _friend, _other];
      for (var i = 0; i < users.length; i++) {
        await sql(
          '''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
''',
          {'id': users[i], 'key': pgTestPublicKey('relnotify', i + 1)},
        );
      }
      final listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(listener.close);
      await listener.execute('LISTEN entity_changes');
      recorder = PgNotificationRecorder(listener.channels['entity_changes']);
      addTearDown(recorder.cancel);
    });

    setUp(() async {
      await sql('DELETE FROM public.vote_user');
      await sql('DELETE FROM public.trust_evidence');
      await sql('DELETE FROM public.user_trust_edge');
      await sql('DELETE FROM public.trust_publish_queue');
      await recorder.drain(sendBarrier: barrier);
    });

    test(
      'a decay-only sweep neither notifies nor expands an audience',
      () async {
        for (final pair in [_ab, _cd, _ef]) {
          await seedEdge(pair, target: 0.55, published: 0.55);
          await seedHelpedEvidence(pair);
        }
        await recorder.drain(sendBarrier: barrier);

        final (pairs, calls) = await db.withTransaction(() async {
          await db.customStatement("SET LOCAL track_functions = 'all'");
          final before = await _recipientCalls(db);
          final pairs = await sweep();
          return (pairs, await _recipientCalls(db) - before);
        }, kind: MainDbWorkKind.full);
        expect(pairs, [_ab, _cd, _ef]);
        final targets = await sql(
          'SELECT target_w FROM public.user_trust_edge ORDER BY subject',
        );
        expect(
          targets.map((row) => row.single),
          everyElement(closeTo(0.5, 0.001)),
        );
        expect(await sql('SELECT * FROM public.trust_publish_queue'), isEmpty);
        expect(
          {
            'relationship notifications': await takeRelationships(),
            'recipient calls': calls,
          },
          {'relationship notifications': isEmpty, 'recipient calls': 0},
        );
      },
    );

    test(
      'projection announces trust starting and ending to mutual friends',
      () async {
        await seedEdge(_ab, target: 0, published: 0.5);
        await seedHelpedEvidence(_ab);
        await sql(
          '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@a, @friend, 1), (@friend, @a, 1)
''',
          {'a': _a, 'friend': _friend},
        );
        final audience = await recipients(_a, _b);
        expect(audience, unorderedEquals([_a, _b, _friend]));
        await recorder.drain(sendBarrier: barrier);

        await project();
        expectEvent(await takeRelationships(), 'update', audience);
        Future<Object?> targetWeight() async => (await sql(
          'SELECT target_w FROM public.user_trust_edge',
        )).single.single;
        expect(await targetWeight(), closeTo(0.5, 0.001));

        await sql('UPDATE public.trust_evidence SET retracted_at = now()');
        await project();
        expect(await targetWeight(), 0);
        expectEvent(await takeRelationships(), 'update', audience);
      },
    );

    test(
      'a sweep preserves projection, publication queue and timestamp semantics',
      () async {
        const initialWeights = [(_ab, 0.55), (_cd, 0.2), (_ef, 0.0)];
        for (final (pair, weight) in initialWeights) {
          await seedEdge(pair, target: weight, published: weight);
          await seedHelpedEvidence(pair);
        }
        await recorder.drain(sendBarrier: barrier);
        await db.withTransaction(() async {
          expect(await sweep(), [_ab, _cd, _ef]);
          // Compare in Postgres against the same transaction timestamp used
          // by the projection, without parsing a timestamp or measuring time.
          final stamps = await db.customSelect('''
SELECT subject, updated_at = now() AS updated_in_sweep,
       created_at = now() AS created_in_sweep,
       created_at = TIMESTAMPTZ '2000-01-01 00:00:00+00' AS original_creation
FROM public.user_trust_edge ORDER BY subject, object
''').get();
          expect(
            stamps.map(
              (row) => (
                row.read<String>('subject'),
                row.read<bool>('updated_in_sweep'),
                row.read<bool>('created_in_sweep'),
                row.read<bool>('original_creation'),
              ),
            ),
            [
              (_a, true, false, true),
              (_c, true, false, true),
              (_friend, true, true, false),
            ],
          );
        }, kind: MainDbWorkKind.full);

        final edges = await sql('''
SELECT subject, object, trust_w, wall_d, target_w, prev_sent_weight
FROM public.user_trust_edge ORDER BY subject, object
''');
        expect(edges, hasLength(initialWeights.length));
        for (var i = 0; i < edges.length; i++) {
          final (pair, weight) = initialWeights[i];
          expect(edges[i], [
            pair.$1,
            pair.$2,
            closeTo(0.5, 0.001),
            0,
            closeTo(0.5, 0.001),
            weight,
          ]);
        }
        final queue = await sql('''
SELECT subject_user_id, object_user_id FROM public.trust_publish_queue
ORDER BY subject_user_id, object_user_id
''');
        expect(queue.map((row) => (row[0], row[1])), [_cd, _ef]);
        expect((await takeRelationships()).map((event) => event['id']), [
          _friend,
        ]);
      },
    );

    for (final assignment in [
      'trust_w = 0.8',
      'wall_d = 0.2',
      "updated_at = '2001-01-01'",
    ]) {
      test('changing only ${assignment.split(' ').first} is silent', () async {
        await seedEdge(_ab, target: 0.5, published: 0.5);
        await recorder.drain(sendBarrier: barrier);
        final updated = await sql(
          'UPDATE public.user_trust_edge SET $assignment',
        );
        expect(updated.affectedRows, 1);
        expect(await takeRelationships(), isEmpty);
      });
    }

    for (final (from, to) in [(0.5, 0.8), (-0.3, -0.5)]) {
      test('same-sign target change $from to $to is silent', () async {
        await seedEdge(_ab, target: from, published: from);
        await recorder.drain(sendBarrier: barrier);
        final updated = await sql(
          'UPDATE public.user_trust_edge SET target_w = @to',
          {'to': to},
        );
        expect(updated.affectedRows, 1);
        expect(await takeRelationships(), isEmpty);
      });
    }

    for (final (from, to) in [
      (0.0, 0.5),
      (0.5, 0.0),
      (0.5, -1.0),
      (-1.0, 0.0),
    ]) {
      test('target sign change $from to $to notifies once', () async {
        await seedEdge(_ab, target: from, published: 0.2);
        await recorder.drain(sendBarrier: barrier);
        await sql('UPDATE public.user_trust_edge SET target_w = @to', {
          'to': to,
        });
        expectEvent(await takeRelationships(), 'update', [_a, _b]);
      });
    }

    test(
      'a mixed update only notifies the changed pair and its audience',
      () async {
        await seedEdge(_ab, target: 0.5, published: 0.2);
        await seedEdge(_cd, target: 0.5, published: 0.2);
        final audience = await recipients(_a, _b);
        expect(audience, unorderedEquals([_a, _b]));
        await recorder.drain(sendBarrier: barrier);

        final updated = await sql(
          '''
UPDATE public.user_trust_edge
SET prev_sent_weight = CASE WHEN subject = @a THEN target_w ELSE prev_sent_weight END,
    updated_at = CASE WHEN subject = @c THEN now() ELSE updated_at END
WHERE (subject, object) IN ((@a, @b), (@c, @d))
''',
          {'a': _a, 'b': _b, 'c': _c, 'd': _d},
        );
        expect(updated.affectedRows, 2);
        expectEvent(await takeRelationships(), 'update', audience);
      },
    );

    test('edge insert and delete still notify', () async {
      await seedEdge(_ab, target: 0.5, published: 0);
      expectEvent(await takeRelationships(), 'insert', [_a, _b]);
      await sql('DELETE FROM public.user_trust_edge');
      expectEvent(await takeRelationships(), 'delete', [_a, _b]);
    });

    test('vote writes, including an unchanged amount, still notify', () async {
      await sql(
        '''
INSERT INTO public.vote_user (subject, object, amount) VALUES (@s, @o, 1)
''',
        {'s': _a, 'o': _b},
      );
      expectEvent(await takeRelationships(), 'insert', [_a, _b]);
      await sql('UPDATE public.vote_user SET amount = -1');
      expectEvent(await takeRelationships(), 'update', [_a, _b]);
      await sql('UPDATE public.vote_user SET amount = amount');
      expectEvent(await takeRelationships(), 'update', [_a, _b]);
      await sql('DELETE FROM public.vote_user');
      expectEvent(await takeRelationships(), 'delete', [_a, _b]);
    });

    test(
      'transaction-local suppression still silences edges and votes',
      () async {
        await seedEdge(_ab, target: 0.5, published: 0.5);
        await sql(
          '''
INSERT INTO public.vote_user (subject, object, amount) VALUES (@s, @o, 1)
''',
          {'s': _a, 'o': _b},
        );
        await recorder.drain(sendBarrier: barrier);

        await session.writer.runTx((tx) async {
          await tx.execute(
            "SELECT set_config('tentura.suppress_relationship_notify', '1', true)",
          );
          final edge = await tx.execute(
            'UPDATE public.user_trust_edge SET target_w = 0',
          );
          final vote = await tx.execute(
            'UPDATE public.vote_user SET amount = -1',
          );
          expect(edge.affectedRows, 1);
          expect(vote.affectedRows, 1);
        });
        expect(await takeRelationships(), isEmpty);
      },
    );
  }, skip: skipReason);
}

Future<int> _recipientCalls(TenturaDb db) async => (await db.customSelect('''
SELECT coalesce((
  SELECT calls FROM pg_stat_xact_user_functions
  WHERE funcid = 'public.realtime_subject_recipients(text[])'::regprocedure
), 0)::int AS calls
''').getSingle()).read<int>('calls');
