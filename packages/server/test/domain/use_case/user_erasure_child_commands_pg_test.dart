@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/erasure_child_command_fixture.dart';
import '../../support/pg_test_public_keys.dart';

const _directActor = 'Uac0000000001';
const _mutationActor = 'Uac0000000002';
const _keeper = 'Uac0000000003';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CHILD_COMMAND_ERASURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_child_command_erasure',
    useDevBindings: true,
  );
  group('Account erasure with child-create history', () {
    late Connection writer;

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      addTearDown(() => getIt.reset());
      await configureDependencies(target.databaseEnv);
      await getIt.allReady(ignorePendingAsyncCreation: true);

      for (final (index, actor) in [
        _directActor,
        _mutationActor,
        _keeper,
      ].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': actor,
            'key': pgTestPublicKey('childerase', index + 1),
          },
        );
        // Different actors can reuse the same client command id. This catches
        // deletion by command id instead of by actor (or deletion of all rows).
        await seedErasureChildCommand(
          writer,
          actor: actor,
          command: 'same-command',
        );
      }
      await seedErasureChildCommand(
        writer,
        actor: _directActor,
        command: 'another-command',
      );
    });

    Future<List<String>> commandRows(String actor) async {
      final rows = await writer.execute(
        Sql.named('''
SELECT row_to_json(c)::text FROM public.beacon_child_commands c
WHERE c.actor_user_id = @actor ORDER BY c.client_command_id
'''),
        parameters: {'actor': actor},
      );
      return [for (final row in rows) row.single! as String];
    }

    test('erases only the deleted account’s child commands', () async {
      expect(await commandRows(_directActor), hasLength(2));
      final kept = await commandRows(_keeper);
      expect(kept, hasLength(1));

      expect(
        await getIt<AccountErasureCase>().deleteById(id: _directActor),
        isTrue,
      );

      expect(await erasureAccountCount(writer, _directActor), 0);
      expect(await commandRows(_directActor), isEmpty);
      expect(await erasureAccountCount(writer, _keeper), 1);
      expect(await commandRows(_keeper), kept);
    });

    test(
      'userDelete succeeds for the signed-in actor with child commands',
      () async {
        expect(await erasureAccountCount(writer, _mutationActor), 1);
        expect(await commandRows(_mutationActor), hasLength(1));

        final data = await graphqlSchema.parseAndExecute(
          'mutation { userDelete }',
          globalVariables: {
            kGlobalInputQueryJwt: JwtEntity(sub: _mutationActor),
          },
        );

        expect(data, {'userDelete': true});
        expect(await erasureAccountCount(writer, _mutationActor), 0);
        expect(await commandRows(_mutationActor), isEmpty);
      },
    );
  }, skip: await pgSkipReason(target));
}
