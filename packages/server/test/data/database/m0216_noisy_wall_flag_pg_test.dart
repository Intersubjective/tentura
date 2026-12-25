@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/trust_preference_repository.dart';

import '../../support/disposable_pg_target.dart';

/// `trust_config.noisy_wall_enabled` (m0216) and the recipient's
/// `user_trust_preference` are still stored and readable, but no value of them
/// changes a trust weight: noisy contact never projects below the pair's own
/// trust. Ban walls follow `wall_publish_enabled` alone.
const _sender = 'Um0216sender01';
const _recipient = 'Um0216recip001';
const _other = 'Um0216other001';

const _kindHelped = 2;
const _kindNoisy = 7;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_M0216_NOISY_WALL_FLAG_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_m0216_noisy_flag',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false as Object
      : 'Postgres admin database not reachable for disposable test target';

  late DisposablePgWriterSession session;
  late TenturaDb database;
  late TrustPreferenceRepository preferences;
  Connection writer() => session.writer;

  if (reachable) {
    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      database = openDisposablePgDatabase(target);
      preferences = TrustPreferenceRepository(database);
      for (final id in [_sender, _recipient, _other]) {
        await writer().execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'pk-$id') ON CONFLICT DO NOTHING
''');
      }
    });

    setUp(() => _setFlag(writer(), enabled: false));

    tearDown(() async {
      await _setBanSwitch(writer(), enabled: true);
      const ids = "'$_sender', '$_recipient', '$_other'";
      await writer().execute(
        'DELETE FROM public.user_trust_preference WHERE user_id IN ($ids)',
      );
      await writer().execute(
        'DELETE FROM public.trust_publish_queue '
        'WHERE subject_user_id IN ($ids) OR object_user_id IN ($ids)',
      );
      await writer().execute(
        'DELETE FROM public.trust_evidence '
        'WHERE subject_user_id IN ($ids) OR object_user_id IN ($ids)',
      );
      await writer().execute(
        'DELETE FROM public.user_trust_edge '
        'WHERE subject IN ($ids) OR object IN ($ids)',
      );
      await writer().execute(
        'DELETE FROM public.user_block '
        'WHERE blocker_id IN ($ids) OR blocked_id IN ($ids)',
      );
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });
  }

  test(
    'migrations leave the noisy wall off and ban walls on',
    () async {
      final rows = await writer().execute('''
SELECT key, value::text FROM public.trust_config
WHERE key IN ('noisy_wall_enabled', 'wall_publish_enabled') ORDER BY key
''');
      expect(
        {for (final r in rows) r[0]! as String: r[1]! as String},
        {'noisy_wall_enabled': 'false', 'wall_publish_enabled': 'true'},
      );
    },
    skip: skipReason,
  );

  test(
    'off: three noisy observations keep their evidence but project no wall',
    () async {
      await _insertEvidence(writer(), kind: _kindNoisy, count: 3, key: 'n3');
      expect((await _fold(writer())).nNoisy, closeTo(3, 1e-3));
      await _project(writer());
      expect(await _edge(writer()), isNull);
      expect(await _queued(writer()), isFalse);
    },
    skip: skipReason,
  );

  test(
    'on: ten noisy observations without trust leave no edge and publish '
    'nothing',
    () async {
      await _switchOn(writer(), preferences);
      await _insertEvidence(writer(), kind: _kindNoisy, count: 10, key: 'n10');
      await _project(writer());
      expect(await _edge(writer()), isNull);
      expect(await _queued(writer()), isFalse);
    },
    skip: skipReason,
  );

  for (final enabled in [false, true]) {
    final setting = enabled ? 'on' : 'off';

    test(
      '$setting: trust from help older than 180 days is projected as is, '
      'whatever the noise',
      () async {
        if (enabled) await _switchOn(writer(), preferences);
        await _insertDormantTrustWithNoise(writer());
        final fold = await _fold(writer());
        expect(fold.nNoisy, closeTo(10, 1e-3));
        expect(fold.trustRecent, lessThan(0.05));
        expect(fold.trustW, greaterThan(0.3));

        await _project(writer());
        final edge = (await _edge(writer()))!;
        expect(edge.target, closeTo(fold.trustW, 1e-6));
        expect(edge.trustW, edge.target);
        expect(edge.wallD, 0);
      },
      skip: skipReason,
    );

    test(
      '$setting: a ban projects -1 and records no noisy level',
      () async {
        if (enabled) await _switchOn(writer(), preferences);
        await _block(writer());
        await _project(writer());
        expect((await _edge(writer()))!.target, -1);

        await _insertEvidence(
          writer(),
          kind: _kindNoisy,
          count: 10,
          key: 'n10',
        );
        await _project(writer());
        final edge = (await _edge(writer()))!;
        expect(edge.target, -1);
        expect(edge.wallD, 0);
      },
      skip: skipReason,
    );
  }

  test(
    'on: projecting a pair published as a noisy wall brings it to 0 and '
    'queues the correction',
    () async {
      await _switchOn(writer(), preferences);
      await _insertEvidence(writer(), kind: _kindNoisy, count: 10, key: 'n10');
      await writer().execute('''
INSERT INTO public.user_trust_edge
  (subject, object, trust_w, wall_d, target_w, prev_sent_weight)
VALUES ('$_recipient', '$_sender', 0, 0.6, -0.6, -0.6)
''');
      await _project(writer());
      final edge = (await _edge(writer()))!;
      expect(edge.target, 0);
      expect(edge.wallD, 0);
      expect(
        await _queued(writer()),
        isTrue,
        reason: 'MeritRank must drop the -0.6 edge',
      );
    },
    skip: skipReason,
  );

  group('ban walls switched off (wall_publish_enabled false)', () {
    for (final trusted in [false, true]) {
      test(
        'a published ban ${trusted ? 'over positive trust ' : ''}'
        'goes to 0 and is queued',
        () async {
          await _switchOn(writer(), preferences);
          if (trusted) await _insertDormantTrustWithNoise(writer());
          await _block(writer());
          await _project(writer());
          await _acknowledge(writer());
          expect((await _edge(writer()))!.target, -1);

          await _setBanSwitch(writer(), enabled: false);
          await _project(writer());
          final edge = (await _edge(writer()))!;
          expect(edge.target, 0);
          expect(edge.trustW, trusted ? greaterThan(0.3) : 0);
          expect(await _queued(writer()), isTrue);
          expect(await _queueSize(writer()), 1);
        },
        skip: skipReason,
      );
    }

    test(
      'an unblocked pair keeps its positive trust',
      () async {
        await _switchOn(writer(), preferences);
        await _setBanSwitch(writer(), enabled: false);
        await _insertDormantTrustWithNoise(writer());
        await _project(writer());
        final fold = await _fold(writer());
        expect(fold.trustW, greaterThan(0.3));
        expect((await _edge(writer()))!.target, closeTo(fold.trustW, 1e-6));
      },
      skip: skipReason,
    );
  });

  group('user preference', () {
    test(
      'no row follows the default; a row overrides it for its owner only',
      () async {
        expect(await preferences.noisyWallEnabled(_recipient), isFalse);
        await _setFlag(writer(), enabled: true);
        expect(await preferences.noisyWallEnabled(_recipient), isTrue);

        await preferences.setNoisyWallEnabled(
          userId: _recipient,
          enabled: false,
        );
        expect(await preferences.noisyWallEnabled(_recipient), isFalse);
        expect(await preferences.noisyWallEnabled(_other), isTrue);
      },
      skip: skipReason,
    );

    test(
      'toggling it is stored but changes no trust edge, queues nothing and '
      'leaves the projected target alone',
      () async {
        await _insertDormantTrustWithNoise(writer());
        await _insertEvidence(
          writer(),
          object: _other,
          kind: _kindNoisy,
          count: 10,
          key: 'other',
        );
        await _block(writer(), blocked: _other);
        await _project(writer());
        await _project(writer(), object: _other);
        await _acknowledge(writer());
        final trust = (await _edge(writer()))!.target;
        expect(trust, greaterThan(0.3));

        for (final enabled in [true, false]) {
          final before = await _allEdges(writer());
          expect(before, hasLength(2));
          await preferences.setNoisyWallEnabled(
            userId: _recipient,
            enabled: enabled,
          );
          expect(await preferences.noisyWallEnabled(_recipient), enabled);
          expect(
            await _allEdges(writer()),
            before,
            reason: 'enabled=$enabled: whole rows, timestamps included',
          );
          expect(await _queueSize(writer()), 0);

          await _project(writer());
          expect(
            (await _edge(writer()))!.target,
            closeTo(trust, 1e-6),
            reason: 'enabled=$enabled',
          );
          expect(await _queueSize(writer()), 0);
        }
      },
      skip: skipReason,
    );

    test(
      'opting out does not lift a ban wall',
      () async {
        await _block(writer());
        await preferences.setNoisyWallEnabled(
          userId: _recipient,
          enabled: false,
        );
        await _project(writer());
        expect((await _edge(writer()))!.target, -1);
      },
      skip: skipReason,
    );
  });
}

Future<void> _setFlag(Connection writer, {required bool enabled}) =>
    writer.execute(
      Sql.named(
        'UPDATE public.trust_config SET value = to_jsonb(@v::boolean) '
        "WHERE key = 'noisy_wall_enabled'",
      ),
      parameters: {'v': enabled},
    );

Future<void> _setBanSwitch(Connection writer, {required bool enabled}) =>
    writer.execute(
      Sql.named(
        'UPDATE public.trust_config SET value = to_jsonb(@v::boolean) '
        "WHERE key = 'wall_publish_enabled'",
      ),
      parameters: {'v': enabled},
    );

/// The noisy switch on both by default and by the recipient's own choice.
Future<void> _switchOn(
  Connection writer,
  TrustPreferenceRepository preferences,
) async {
  await _setFlag(writer, enabled: true);
  await preferences.setNoisyWallEnabled(userId: _recipient, enabled: true);
}

Future<void> _block(Connection writer, {String blocked = _sender}) =>
    writer.execute(
      'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
      "VALUES ('$_recipient', '$blocked', '$blocked')",
    );

/// Help old enough not to count as recent, plus ten live noisy observations.
Future<void> _insertDormantTrustWithNoise(Connection writer) async {
  await _insertEvidence(
    writer,
    kind: _kindHelped,
    count: 1,
    key: 'helped',
    age: const Duration(days: 181),
  );
  await _insertEvidence(writer, kind: _kindNoisy, count: 10, key: 'n10');
}

Future<void> _insertEvidence(
  Connection writer, {
  required int kind,
  required double count,
  required String key,
  String object = _sender,
  Duration age = Duration.zero,
}) => writer.execute(
  Sql.named('''
INSERT INTO public.trust_evidence (
  id, subject_user_id, object_user_id, kind, count, source_key, occurred_at
) VALUES (@id, @s, @o, @kind, @count, @key, now() - @age::interval)
'''),
  parameters: {
    'id': 'Tm0216$key',
    's': _recipient,
    'o': object,
    'kind': kind,
    'count': count,
    'key': 'm0216:$key',
    'age': '${age.inSeconds} seconds',
  },
);

Future<void> _project(Connection writer, {String object = _sender}) =>
    writer.execute(
      Sql.named('SELECT public.trust_project_pair(@s, @o)'),
      parameters: {'s': _recipient, 'o': object},
    );

/// What the publisher does once MeritRank has taken every projected target.
Future<void> _acknowledge(Connection writer) async {
  await writer.execute(
    'UPDATE public.user_trust_edge SET prev_sent_weight = target_w',
  );
  await writer.execute('DELETE FROM public.trust_publish_queue');
}

Future<({double trustW, double trustRecent, double nNoisy})> _fold(
  Connection writer,
) async {
  final row = (await writer.execute(
    Sql.named(
      'SELECT trust_w, trust_recent, n_noisy '
      'FROM public.trust_fold_pair(@s, @o)',
    ),
    parameters: {'s': _recipient, 'o': _sender},
  )).single;
  return (
    trustW: row[0]! as double,
    trustRecent: row[1]! as double,
    nNoisy: row[2]! as double,
  );
}

/// The stored recipient → sender row, or null when there is none.
Future<({double trustW, double wallD, double target})?> _edge(
  Connection writer,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT trust_w, wall_d, target_w FROM public.user_trust_edge '
      'WHERE subject = @s AND object = @o',
    ),
    parameters: {'s': _recipient, 'o': _sender},
  );
  if (rows.isEmpty) return null;
  final row = rows.single;
  return (
    trustW: row[0]! as double,
    wallD: row[1]! as double,
    target: row[2]! as double,
  );
}

Future<List<String>> _allEdges(Connection writer) async => [
  for (final row in await writer.execute(
    'SELECT to_jsonb(e)::text FROM public.user_trust_edge e '
    'ORDER BY e.subject, e.object',
  ))
    row.single! as String,
];

Future<int> _queueSize(Connection writer) async =>
    (await writer.execute(
          'SELECT count(*)::int FROM public.trust_publish_queue',
        )).single.single!
        as int;

Future<bool> _queued(Connection writer) async => (await writer.execute(
  Sql.named(
    'SELECT 1 FROM public.trust_publish_queue '
    'WHERE subject_user_id = @s AND object_user_id = @o',
  ),
  parameters: {'s': _recipient, 'o': _sender},
)).isNotEmpty;
