import 'dart:convert';

import 'package:postgres/postgres.dart' show Connection;
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:test/test.dart';

import 'disposable_pg_target.dart';

const smallViewer = 'UscoresSmall';
const largeViewer = 'UscoresLarge';
const unrankedFriend = 'UscoresAbsent';
const scoreContext = 'scores-local';

// Verified against rating() alone before the upgrade, for both list sizes.
const ratingBaseCalls = 1;
const ratingCallBudget = ratingBaseCalls + 1; // One bulk user.scores lookup.

const _solo = 'UscoresSolo';
const _rated = [
  'UscoresPeer1',
  'UscoresPeer2',
  'UscoresPeer3',
  'UscoresPeer4',
  'UscoresPeer5',
  'UscoresPeer6',
];
final _friends = [..._rated.take(5), unrankedFriend];

typedef UserScores = Map<String, List<Map<String, num>>>;

/// Keep the Hasura relationship and computed-field lateral joins, omitting
/// unrelated UserModel fields. Each read is one statement, not a Dart loop.
enum ScoreRead {
  friends,
  rating,
  contextualRating,
  profile;

  List<String> peers(String viewer) {
    if (viewer == smallViewer) return [_solo];
    return switch (this) {
      friends => _friends,
      rating || contextualRating => _rated,
      profile => [_rated.first],
    };
  }

  String get _context => this == contextualRating ? scoreContext : '';

  String _session(String viewer) => jsonEncode({
    'x-hasura-role': 'user',
    'x-hasura-user-id': viewer,
    if (_context.isNotEmpty) 'x-hasura-query-context': _context,
  });

  String _ratingSql(String viewer) =>
      "SELECT dst AS id FROM public.rating('$_context', '${_session(viewer)}'::json)";

  String sql(String viewer) {
    final session = _session(viewer);
    final source = switch (this) {
      friends =>
        '''
SELECT object AS id FROM public.vote_user
WHERE subject = '$viewer' AND amount > 0''',
      rating || contextualRating => _ratingSql(viewer),
      profile => "SELECT '${_rated.first}'::text AS id",
    };
    return '''
SELECT coalesce(json_agg(json_build_object('user', json_build_object(
  'id', u.id, 'scores', s.scores
))), '[]') AS root
FROM ($source) list
LEFT JOIN LATERAL (
  SELECT * FROM public."user" u
  WHERE u.id = list.id AND NOT public.user_hidden_for_viewer(u, '$session'::json)
  LIMIT 1
) u ON true
LEFT JOIN LATERAL (
  SELECT coalesce(json_agg(json_build_object(
    'src_score', score.src_score, 'dst_score', score.dst_score
  )), '[]') AS scores
  FROM public.user_get_scores(u, hasura_session => '$session'::json) score
) s ON true
''';
  }
}

UserScores readUserScores(Object? rows) {
  final result = <String, List<Map<String, num>>>{};
  for (final row in (rows! as List).cast<Map<String, dynamic>>()) {
    final user = row['user'] as Map<String, dynamic>;
    final id = user['id'] as String;
    expect(result, isNot(contains(id)), reason: 'duplicate user $id');
    final scores = (user['scores'] as List).cast<Map<String, dynamic>>();
    for (final score in scores) {
      expect(score.keys, unorderedEquals(['src_score', 'dst_score']));
      expect(score.values, everyElement(isA<num>()), reason: 'scores for $id');
    }
    result[id] = scores.map(Map<String, num>.from).toList();
  }
  return result;
}

class UserScoresFixture {
  UserScoresFixture._(this._db);

  final TenturaDb _db;
  final _oracle = <(ScoreRead, String), UserScores>{};

  UserScores before(ScoreRead read, String viewer) => _oracle[(read, viewer)]!;

  static Future<UserScoresFixture> setUp(DisposablePgTarget target) async {
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
      // Last schema with the original m0193 rating and user_get_scores.
      lastInclusiveVersion: '0404',
    );
    final db = openDisposablePgDatabase(target);
    addTearDown(() => tearDownDisposablePgWriter(session: session, drift: db));
    final writer = session.writer;
    await _seed(writer);
    final fixture = UserScoresFixture._(db);
    for (final read in ScoreRead.values) {
      for (final viewer in [smallViewer, largeViewer]) {
        if (read == ScoreRead.profile && viewer == smallViewer) continue;
        final rows = await writer.execute(read.sql(viewer));
        final scores = readUserScores(rows.single.single);
        // Rating can include a self-score in addition to the seeded peers.
        // Keep it in the oracle and in the measured query, not the peer count.
        final ids = scores.keys.toSet();
        if (read == ScoreRead.rating || read == ScoreRead.contextualRating) {
          // Control: measure just the list source on this same backend.
          // With a self-rating, one peer means two computed-field rows,
          // not two RPCs for rating() itself.
          final start = await _attempts(writer);
          final rated = await writer.execute(read._ratingSql(viewer));
          final fixedCalls = await _attempts(writer) - start;
          expect(rated.map((row) => row.single), unorderedEquals(ids));
          expect(
            fixedCalls,
            ratingBaseCalls,
            reason: '$read alone for $viewer',
          );
          ids.remove(viewer);
        }
        expect(ids, unorderedEquals(read.peers(viewer)));
        for (final entry in scores.entries) {
          if (entry.key == unrankedFriend) continue;
          expect(entry.value, hasLength(1), reason: '$read ${entry.key}');
        }
        fixture._oracle[(read, viewer)] = scores;
      }
    }
    // A context-insensitive implementation must not match both oracles.
    expect(
      fixture.before(ScoreRead.contextualRating, largeViewer),
      isNot(equals(fixture.before(ScoreRead.rating, largeViewer))),
    );
    await migrateDbSchemaThrough(writer, migrationsForTesting.last.version);
    return fixture;
  }

  /// A fresh read-only transaction pins both counter samples to the query's
  /// backend and prevents one list from warming another's transaction memo.
  Future<({int attempts, UserScores scores})> measure(String sql) =>
      _db.withReadSnapshot(() async {
        final before = await _db.mrRpcAttempts();
        final row = await _db
            .customSelect('SELECT root::text AS payload FROM ($sql) q(root)')
            .getSingle();
        final attempts = await _db.mrRpcAttempts() - before;
        return (
          attempts: attempts,
          scores: readUserScores(jsonDecode(row.read<String>('payload'))),
        );
      });
}

Future<int> _attempts(Connection writer) async =>
    (await writer.execute('SELECT public.mr_rpc_attempts()')).single.single!
        as int;

Future<void> _seed(Connection writer) async {
  for (final id in [
    smallViewer,
    largeViewer,
    _solo,
    ..._rated,
    unrankedFriend,
  ]) {
    await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$id', '$id', 'pk-$id', now(), now())
''');
  }
  for (final (viewer, friend) in [
    (smallViewer, _solo),
    for (final id in _friends) (largeViewer, id),
  ]) {
    await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$viewer', '$friend', 1, now(), now())
''');
  }

  // SQL trust and published edges intentionally differ: the sixth friend
  // has no MR path, and the sixth rated peer is not on the People list.
  await writer.execute('SELECT public.mr_reset()');
  for (final context in ['', scoreContext]) {
    for (final (viewer, peers) in [
      (smallViewer, [_solo]),
      (largeViewer, _rated),
    ]) {
      for (final (i, peer) in peers.indexed) {
        final weight = context.isEmpty ? (i + 2) / 10 : (8 - i) / 10;
        await writer.execute('''
SELECT public.mr_put_edge('$viewer', '$peer', $weight::float8, '$context', 0)
''');
        if (context.isEmpty) {
          await writer.execute('''
SELECT public.mr_put_edge('$peer', '$viewer', 0.75::float8, '', 0)
''');
        }
      }
    }
  }
  await writer.execute('SELECT public.mr_sync(5000)');
}
