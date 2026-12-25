@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_room_repository.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_POLL_OWN_SCORE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_poll_own_score',
  );
  final skipReason = await pgSkipReason(target);
  late DisposablePgWriterSession session;
  late TenturaDb db;
  late BeaconRoomRepository room;

  const authorId = 'Uscoreauthor';
  const firstId = 'Uscorefirst';
  const secondId = 'Uscoresecond';
  const beaconId = 'Bpollscores';

  setUpAll(() async {
    if (skipReason != null) return;
    session = await setUpDisposablePgWriter(target: target);
    db = TenturaDb(target.databaseEnv);
    room = BeaconRoomRepository(db);
  });

  tearDownAll(() async {
    if (skipReason != null) return;
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  /// The viewer's variants of a poll, keyed by description.
  Future<Map<String, Map<String, dynamic>>> read(
    String pollId,
    String viewerId,
  ) async {
    final rows = await room.listMessagesEnriched(
      beaconId: beaconId,
      viewerUserId: viewerId,
      limit: 10,
    );
    final row = rows.singleWhere((row) => row['id'] == 'M$pollId');
    final poll =
        jsonDecode(row['pollDataJson']! as String) as Map<String, dynamic>;
    final variants = (poll['variants']! as List).cast<Map<String, dynamic>>();
    return {for (final v in variants) v['description'] as String: v};
  }

  // The field's spelling is not part of this test. Known public aggregates
  // and voter IDs are not individual ratings; everything else in the variant
  // must be absent/null or exactly the viewer's one scalar score.
  Iterable<Object?> privateValues(Map<String, dynamic> variant) => variant
      .entries
      .where(
        (entry) =>
            !const {
              'id',
              'description',
              'votesCount',
              'avgScore',
              'voterIds',
            }.contains(entry.key) &&
            entry.value != null,
      )
      .map((entry) => entry.value);

  setUpAll(() async {
    if (skipReason != null) return;
    final writer = session.writer;
    final users = [authorId, firstId, secondId];
    for (var i = 0; i < users.length; i++) {
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @id, @key)',
        ),
        parameters: {
          'id': users[i],
          'key': pgTestPublicKey('pollscores', i + 1),
        },
      );
    }
    await writer.execute(
      'INSERT INTO public.beacon (id, user_id, title, description) '
      "VALUES ('$beaconId', '$authorId', 'Planning', 'Rate the days')",
    );
    for (final pollId in ['Pscorenamed', 'Pscoreanon']) {
      final anonymous = pollId == 'Pscoreanon';
      await writer.execute(
        'INSERT INTO public.polling '
        '(id, author_id, question, is_anonymous, poll_type) '
        "VALUES ('$pollId', '$authorId', 'How good?', $anonymous, 'range')",
      );
      await writer.execute(
        'INSERT INTO public.polling_variant (id, polling_id, description) '
        "VALUES ('V${pollId}a', '$pollId', 'Monday'), "
        "('V${pollId}b', '$pollId', 'Tuesday')",
      );
      await writer.execute(
        'INSERT INTO public.polling_act '
        '(author_id, polling_id, polling_variant_id, score) VALUES '
        "('$firstId', '$pollId', 'V${pollId}a', 5), "
        "('$secondId', '$pollId', 'V${pollId}a', 2), "
        "('$secondId', '$pollId', 'V${pollId}b', 3)",
      );
      await writer.execute(
        'INSERT INTO public.beacon_room_message '
        '(id, beacon_id, author_id, body, linked_polling_id) '
        "VALUES ('M$pollId', '$beaconId', '$authorId', '', '$pollId')",
      );
    }
  });

  for (final (kind, pollId) in [
    ('named', 'Pscorenamed'),
    ('anonymous', 'Pscoreanon'),
  ]) {
    test(
      'only the requesting voter’s scores are revealed in a $kind range poll',
      () async {
        final first = await read(pollId, firstId);
        final second = await read(pollId, secondId);
        final author = await read(pollId, authorId);

        expect(first['Monday']!['avgScore'], 3.5);
        expect(
          {
            'first Monday': privateValues(first['Monday']!).toList(),
            'first Tuesday': privateValues(first['Tuesday']!).toList(),
            'second Monday': privateValues(second['Monday']!).toList(),
            'second Tuesday': privateValues(second['Tuesday']!).toList(),
            'author Monday': privateValues(author['Monday']!).toList(),
            'author Tuesday': privateValues(author['Tuesday']!).toList(),
          },
          {
            'first Monday': [5],
            'first Tuesday': <int>[],
            'second Monday': [2],
            'second Tuesday': [3],
            'author Monday': <int>[],
            'author Tuesday': <int>[],
          },
        );
      },
      skip: skipReason,
    );
  }
}
