@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io' show File;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/hasura_pg_jwt_keys.dart';
import '../../../support/isolated_hasura_session.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _origin = 'http://127.0.0.1:2080';
const _owner = 'U1a117e000031';
const _contact = 'U1a117e000032';
const _person = 'PH000000000031';
const _acceptedAt = '2026-10-01T12:30:00Z';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_DELETION_HISTORY_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_deletion_history',
  );
  final skip = await pgSkipReason(target);
  final hasDocker =
      skip == null && await IsolatedHasuraSession.isDockerAvailable();

  group('Removing a private map entry', () {
    late Connection writer;
    late Handler handler;
    late String ownerToken;
    final keys = loadJwtKeysForHasuraPgTests();

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      writer = session.writer;
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });

      final db = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: keys.publicKey,
          privateKey: keys.privateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          maxConnectionCount: 8,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      handler = (await getIt.getAsync<RootRouter>()).routeHandler();
      ownerToken = getIt<AuthCase>().issueAccessToken(_owner).rawToken;
    });

    setUp(() async {
      await writer.execute('TRUNCATE TABLE public."user" CASCADE');
      for (final (index, id) in [_owner, _contact].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {'id': id, 'key': pgTestPublicKey('removal', index + 1)},
        );
      }
      await writer.executeWithOwnerScopes(
        [_owner],
        '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES ('$_person', '$_owner', 'Anna K.')
''',
      );
    });

    Future<Map<String, Object?>> mutate(
      String query,
      Map<String, Object?> variables, {
      String? actor,
    }) async {
      final token = actor == null
          ? ownerToken
          : getIt<AuthCase>().issueAccessToken(actor).rawToken;
      final reply = await handler(
        Request(
          'POST',
          Uri.parse('$_origin/api/v2/graphql'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({'query': query, 'variables': variables}),
        ),
      );
      final body = await reply.readAsString();
      expect(reply.statusCode, 200, reason: body);
      return jsonDecode(body) as Map<String, Object?>;
    }

    Future<void> removeEntry() async {
      final reply = await mutate(
        r'mutation RemoveEntry($id: String!) { phantomDelete(id: $id) }',
        {'id': _person},
      );
      // Either a completed mutation or an application-level refusal is valid.
      if (reply['errors'] == null) {
        expect(reply['data'], containsPair('phantomDelete', isA<bool>()));
      } else {
        expect(reply['errors'], [
          containsPair(
            'extensions',
            containsPair('code', allOf(isA<String>(), isNot('1000'))),
          ),
        ], reason: jsonEncode(reply));
      }
    }

    Future<List<Map<String, Object?>>> mergeHistory() async => [
      for (final row in await writer.execute('''
SELECT id, owner_id, user_id, origin, undo
FROM public.phantom_merge WHERE owner_id = '$_owner'
'''))
        row.toColumnMap(),
    ];

    test(
      'preserves the owner’s accepted invitation and its acceptance time',
      () async {
        final invite = await writer.executeWithOwnerScopes(
          [_owner],
          '''
INSERT INTO public.invitation
  (user_id, phantom_id, addressee_name, invited_id, accepted_at, invite_origin)
VALUES ('$_owner', '$_person', 'Anna K.', '$_contact', '$_acceptedAt', 'existing_account')
RETURNING id
''',
        );
        expect(await mergeHistory(), isEmpty);
        expect(
          await writer.execute('''
SELECT id FROM public.phantom_merge_job WHERE phantom_id = '$_person'
'''),
          isEmpty,
        );

        final hasura = await IsolatedHasuraSession.start(
          databaseEnv: target.databaseEnv,
          jwtPublicPem: keys.publicKey,
        );
        addTearDown(hasura.stop);
        await hasura.applyRepoMetadata();
        final query = File(
          '../client/lib/features/invitation/data/gql/'
          'invitations_fetch_by_user_id.graphql',
        ).readAsStringSync();

        Future<List<({Object? id, Object? invitedId, DateTime acceptedAt})>>
        acceptedInvitations() async {
          final reply = await http.post(
            Uri.parse('${hasura.baseUrl}/v1/graphql'),
            headers: {
              'content-type': 'application/json',
              'authorization': 'Bearer $ownerToken',
            },
            body: jsonEncode({
              'query': query,
              'variables': {'created_at_gt': '2026-09-01T00:00:00Z'},
            }),
          );
          expect(reply.statusCode, 200, reason: reply.body);
          final body = jsonDecode(reply.body) as Map<String, Object?>;
          expect(body['errors'], isNull, reason: reply.body);
          final data = body['data']! as Map<String, Object?>;
          final rows = (data['accepted']! as List<Object?>)
              .cast<Map<String, Object?>>();
          return [
            for (final row in rows)
              (
                id: row['id'],
                invitedId: row['invited_id'],
                acceptedAt: DateTime.parse(row['accepted_at']! as String),
              ),
          ];
        }

        final before = await acceptedInvitations();
        expect(before, [
          (
            id: invite.single.single,
            invitedId: _contact,
            acceptedAt: DateTime.parse(_acceptedAt),
          ),
        ]);

        await removeEntry();

        expect(await acceptedInvitations(), before);
      },
      skip: hasDocker ? false : 'Docker not available',
    );

    test('preserves a manual merge record and its undo data', () async {
      await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$_owner', '$_contact', 1)
''');
      final link = await mutate(
        r'mutation LinkEntry($id: String!, $user: String!) {'
        r' phantomLink(phantomId: $id, userId: $user) }',
        {'id': _person, 'user': _contact},
      );
      expect(link['errors'], isNull, reason: jsonEncode(link));
      expect(link['data'], {'phantomLink': true});
      await confirmPendingLink(
        (query, variables) => mutate(query, variables, actor: _contact),
      );
      expect(
        await writer.execute('''
SELECT id FROM public.invitation
WHERE phantom_id = '$_person' AND invited_id IS NOT NULL
'''),
        isEmpty,
      );
      final before = await mergeHistory();
      expect(before, [
        {
          'id': allOf(isA<String>(), isNotEmpty),
          'owner_id': _owner,
          'user_id': _contact,
          'origin': 3,
          'undo': isNotEmpty,
        },
      ]);

      await removeEntry();

      expect(await mergeHistory(), before);
    });
  }, skip: skip);
}
