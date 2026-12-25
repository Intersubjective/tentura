@Tags(['pg'])
library;

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_polling.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/polling_act_repository.dart';
import 'package:tentura_server/data/repository/polling_repository.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MUTATION_POLLING_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_mutation_polling',
  );
  final skipReason = await pgSkipReason(target);
  const authorId = 'Uemptyvote01';
  const pollId = 'Pemptyvote01';
  const variantId = 'Vemptyvote01';
  const otherVariantId = 'Vemptyvote02';

  const roomOwnerId = 'Uzeroowner01';
  const viewerId = 'Uzeroviewer1';
  const secondId = 'Uzerosecond1';
  const beaconId = 'Bzeroscore01';

  late TenturaDb db;
  late TenturaGraphQL api;
  late BeaconRoomRepository room;
  late DisposablePgWriterSession writerSession;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    db = TenturaDb(target.databaseEnv);
    writerSession = session;
    room = BeaconRoomRepository(db);
    addTearDown(() => tearDownDisposablePgWriter(session: session, drift: db));

    await session.writer.execute(
      'INSERT INTO public."user" (id, display_name, public_key) '
      "VALUES ('$authorId', 'Voter', '${pgTestPublicKey('emptyvote', 1)}')",
    );
    await session.writer.execute(
      'INSERT INTO public.polling (id, author_id, question, poll_type) '
      "VALUES ('$pollId', '$authorId', 'Which day?', 'single')",
    );
    await session.writer.execute(
      'INSERT INTO public.polling_variant (id, polling_id, description) '
      "VALUES ('$variantId', '$pollId', 'Monday'), "
      "('$otherVariantId', '$pollId', 'Tuesday')",
    );

    // A Request chat owned by someone who never votes, with two members.
    for (final (i, userId) in [roomOwnerId, viewerId, secondId].indexed) {
      await session.writer.execute(
        'INSERT INTO public."user" (id, display_name, public_key) '
        "VALUES ('$userId', '$userId', "
        "'${pgTestPublicKey('zeroscore', i + 1)}')",
      );
    }
    await session.writer.execute(
      'INSERT INTO public.beacon (id, user_id, title, description) '
      "VALUES ('$beaconId', '$roomOwnerId', 'Lunch', 'Rate the places')",
    );
    await session.writer.execute(
      'INSERT INTO public.beacon_participant (id, beacon_id, user_id, role, '
      'status, room_access, created_at, updated_at) VALUES '
      "('Pzeropart001', '$beaconId', '$viewerId', 0, 0, "
      '${RoomAccessBits.admitted}, now(), now()), '
      "('Pzeropart002', '$beaconId', '$secondId', 0, 0, "
      '${RoomAccessBits.admitted}, now(), now())',
    );

    final polling = PollingCase(
      PollingActRepository(db),
      PollingRepository(db),
      BeaconRoomRepository(db),
      BeaconHierarchyRepository(db),
      const ProductionDiscussionProductPolicy(),
      env: target.databaseEnv,
      logger: Logger('MutationPollingPgTest'),
    );
    api = TenturaGraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType(
          'Query',
          null,
        )..fields.add(field('ping', graphQLBoolean, resolve: (_, _) => true)),
        mutationType: GraphQLObjectType('Mutation', null)
          ..fields.addAll(MutationPolling(pollingCase: polling).all),
      ),
    );
  });

  test(
    'pollingAct requires exactly one variant for a single-choice poll',
    () async {
      Future<Object?> vote(String variants) => api.parseAndExecute(
        'mutation { pollingAct(pollingId: "$pollId", variantIds: $variants) }',
        globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: authorId)},
      );
      Future<List<String>> storedVariants() async {
        final rows = await db
            .customSelect(
              'SELECT polling_variant_id FROM public.polling_act '
              "WHERE polling_id = '$pollId' AND author_id = '$authorId'",
            )
            .get();
        return rows
            .map((row) => row.read<String>('polling_variant_id'))
            .toList();
      }

      for (final variants in ['[]', '["$variantId", "$otherVariantId"]']) {
        await expectLater(
          vote(variants),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.message,
              'message',
              'single polls accept exactly one variantId',
            ),
          ),
        );
        expect(await storedVariants(), isEmpty);
      }

      expect(await vote('["$variantId"]'), {'pollingAct': true});
      expect(await storedVariants(), [variantId]);
    },
    skip: skipReason,
  );

  /// A named range poll in the Request chat with variants `<id>A` and `<id>B`.
  Future<void> seedRangePoll(String id, {bool allowRevote = true}) async {
    await writerSession.writer.execute(
      'INSERT INTO public.polling '
      '(id, author_id, question, poll_type, is_anonymous, allow_revote) '
      "VALUES ('$id', '$roomOwnerId', 'Rate these', 'range', false, "
      '$allowRevote)',
    );
    await writerSession.writer.execute(
      'INSERT INTO public.polling_variant (id, polling_id, description) '
      "VALUES ('${id}A', '$id', 'Option A'), ('${id}B', '$id', 'Option B')",
    );
    await writerSession.writer.execute(
      'INSERT INTO public.beacon_room_message '
      '(id, beacon_id, author_id, body, linked_polling_id) '
      "VALUES ('M$id', '$beaconId', '$roomOwnerId', '', '$id')",
    );
  }

  Future<Object?> rate(
    String userId,
    String poll,
    List<String> variants,
    int score,
  ) => api.parseAndExecute(
    'mutation { pollingAct(pollingId: "$poll", '
    'variantIds: ${jsonEncode(variants)}, score: $score) }',
    globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: userId)},
  );

  /// Stored ratings of one user in one poll: variant id -> score.
  Future<Map<String, int?>> storedScores(String userId, String poll) async {
    final rows = await db
        .customSelect(
          'SELECT polling_variant_id, score::int AS s FROM public.polling_act '
          "WHERE polling_id = '$poll' AND author_id = '$userId'",
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('polling_variant_id'): row.read<int?>('s'),
    };
  }

  /// The poll as the viewer receives it with the chat message.
  Future<Map<String, dynamic>> viewerPoll(String poll) async {
    final rows = await room.listMessagesEnriched(
      beaconId: beaconId,
      viewerUserId: viewerId,
    );
    final row = rows.singleWhere((row) => row['id'] == 'M$poll');
    return jsonDecode(row['pollDataJson']! as String) as Map<String, dynamic>;
  }

  Map<String, dynamic> variantOf(Map<String, dynamic> poll, String id) =>
      (poll['variants']! as List).cast<Map<String, dynamic>>().singleWhere(
        (variant) => variant['id'] == id,
      );

  test(
    'score 0 removes the viewer rating from the average, count and voter '
    'list of that variant and leaves all other ratings alone',
    () async {
      const poll = 'Pzeroavg';
      const a = '${poll}A';
      const b = '${poll}B';
      await seedRangePoll(poll);
      await rate(viewerId, poll, [a], 4);
      await rate(viewerId, poll, [b], 2);
      await rate(secondId, poll, [a], 2);

      final before = await viewerPoll(poll);
      expect(variantOf(before, a)['votesCount'], 2);
      expect(variantOf(before, a)['avgScore'], 3.0);

      expect(await rate(viewerId, poll, [a], 0), {'pollingAct': true});

      expect(await storedScores(viewerId, poll), {b: 2});
      expect(await storedScores(secondId, poll), {a: 2});
      final after = await viewerPoll(poll);
      expect(variantOf(after, a)['votesCount'], 1);
      expect(variantOf(after, a)['avgScore'], 2.0);
      expect(variantOf(after, a)['voterIds'], [secondId]);
      expect(variantOf(after, b)['votesCount'], 1);
      expect(variantOf(after, b)['avgScore'], 2.0);
      expect(variantOf(after, b)['voterIds'], [viewerId]);
      expect(after['myVariantIds'], [b]);
      expect(after['totalVotes'], 2);
    },
    skip: skipReason,
  );

  test(
    'score 0 clears the last rating only when the poll allows revoting',
    () async {
      const fixedPoll = 'Pzerofixed';
      const fixedVariant = '${fixedPoll}A';
      await seedRangePoll(fixedPoll, allowRevote: false);
      expect(await rate(viewerId, fixedPoll, [fixedVariant], 4), {
        'pollingAct': true,
      });
      expect(await rate(viewerId, fixedPoll, [fixedVariant], 0), {
        'pollingAct': true,
      });
      expect(await storedScores(viewerId, fixedPoll), {fixedVariant: 4});
      final kept = variantOf(await viewerPoll(fixedPoll), fixedVariant);
      expect(kept['votesCount'], 1);
      expect(kept['avgScore'], 4.0);

      const revotablePoll = 'Pzerolast';
      const revotableVariant = '${revotablePoll}A';
      await seedRangePoll(revotablePoll);
      expect(await rate(viewerId, revotablePoll, [revotableVariant], 4), {
        'pollingAct': true,
      });
      expect(await storedScores(viewerId, revotablePoll), {
        revotableVariant: 4,
      });
      expect(await rate(viewerId, revotablePoll, [revotableVariant], 0), {
        'pollingAct': true,
      });

      expect(await storedScores(viewerId, revotablePoll), isEmpty);
      final after = await viewerPoll(revotablePoll);
      expect(after['totalVotes'], 0);
      expect(after['myVariantIds'], isEmpty);
      final cleared = variantOf(after, revotableVariant);
      expect(cleared['votesCount'], 0);
      expect(cleared, containsPair('avgScore', null));
    },
    skip: skipReason,
  );

  for (final (label, allowRevote) in const [
    ('revotable', true),
    ('non-revotable', false),
  ]) {
    test(
      'score 0 before the first rating is a successful no-op on a $label poll',
      () async {
        final poll = 'Pzeronew$allowRevote';
        final a = '${poll}A';
        await seedRangePoll(poll, allowRevote: allowRevote);

        expect(await rate(viewerId, poll, [a], 0), {'pollingAct': true});
        final afterZero = await storedScores(viewerId, poll);

        expect(await rate(viewerId, poll, [a], 3), {'pollingAct': true});
        expect(
          [afterZero, await storedScores(viewerId, poll)],
          [
            <String, int?>{},
            {a: 3},
          ],
        );
      },
      skip: skipReason,
    );
  }
}
