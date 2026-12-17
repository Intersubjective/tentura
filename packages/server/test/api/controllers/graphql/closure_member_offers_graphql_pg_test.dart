@Tags(['pg'])
library;

import 'dart:convert';

import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';

const _beaconId = 'Bcloffers0001';
const _authorId = 'Uclofferauth1';
const _helperId = 'Uclofferhelp1';
const _offers = {
  _helperId: (tags: ['time', 'skill'], text: 'I can repair two bicycles.'),
  'Uclofferhelp2': (tags: ['money'], text: 'I can pay for spare parts.'),
  'Uclofferhelp3': (tags: ['time'], text: 'I can staff the sign-in table.'),
};

const _closureState = r'''
query ClosureState($beaconId: String!) {
  closureState(beaconId: $beaconId) {
    role
    members { id helpTypes offerText }
  }
}
''';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CLOSURE_MEMBER_OFFERS_TEST_DB',
    defaultNamePrefix: 'tentura_test_closure_member_offers',
  );
  final skipReason = await pgSkipReason(target);
  late GraphQL graph;

  group('Closure state member offers', () {
    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      final writer = session.writer;
      for (final (index, id) in [_authorId, ..._offers.keys].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('closureoffers', index + 1),
          },
        );
      }
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_beaconId', '$_authorId', 'Repair day', 'Fix bikes together',
        ${BeaconStatus.reviewOpen.smallintValue})
''');
      await writer.execute('''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$_beaconId', 1, 0, now(), now() + interval '6 days')
''');
      for (final MapEntry(key: helperId, value: offer) in _offers.entries) {
        final ids = {'beaconId': _beaconId, 'helperId': helperId};
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status, help_type, message)
VALUES (@beaconId, @helperId, 0, @tags, @text)
'''),
          parameters: {
            ...ids,
            'tags': jsonEncode(offer.tags),
            'text': offer.text,
          },
        );
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES (@beaconId, 1, @helperId, true)
'''),
          parameters: ids,
        );
      }

      final db = target.databaseEnv;
      await configureDependencies(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse('http://127.0.0.1:2080'),
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          publicOrigin: 'http://127.0.0.1:2080',
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      addTearDown(() => getIt.reset());
      await getIt.allReady(ignorePendingAsyncCreation: true);
      graph = graphqlSchema;
    });

    Future<Map<String, Object?>> memberField(
      String viewerId,
      String role,
      String field,
    ) async {
      final result =
          await graph.parseAndExecute(
                _closureState,
                variableValues: {'beaconId': _beaconId},
                globalVariables: {
                  kGlobalInputQueryJwt: JwtEntity(sub: viewerId),
                },
              )
              as Map<String, dynamic>;
      final state = result['closureState'] as Map<String, dynamic>;
      expect(state['role'], role);
      final members = (state['members'] as List).cast<Map<String, dynamic>>();
      expect(
        members.map((member) => member['id']),
        unorderedEquals(_offers.keys),
      );
      return {
        for (final member in members) member['id'] as String: member[field],
      };
    }

    for (final (viewer, role) in [
      (_authorId, 'author'),
      (_helperId, 'voter'),
    ]) {
      test('$role sees each member’s offered help tags as a list', () async {
        final tags = await memberField(viewer, role, 'helpTypes');
        for (final MapEntry(key: id, value: offer) in _offers.entries) {
          expect(tags[id], unorderedEquals(offer.tags), reason: 'Tags for $id');
        }
      });

      test('$role sees each member’s original offer message', () async {
        expect(await memberField(viewer, role, 'offerText'), {
          for (final MapEntry(key: id, value: offer) in _offers.entries)
            id: offer.text,
        });
      });
    }
  }, skip: skipReason ?? false);
}
