@Tags(['pg'])
library;

import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_polling.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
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

  late TenturaDb db;
  late TenturaGraphQL api;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    db = TenturaDb(target.databaseEnv);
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
}
