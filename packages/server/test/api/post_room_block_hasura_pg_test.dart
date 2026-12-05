@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import '../support/disposable_pg_target.dart';
import '../support/hasura_pg_jwt_keys.dart';
import '../support/isolated_hasura_session.dart';

/// Through a real Hasura, role `user` stops reading the room participants of a
/// Post once the author and the viewer are blocked in either direction, while
/// the participants of a Request stay readable. The Post member reached the
/// room through the forwarder, so the block does not remove their row.
///
/// After the block the member gets no participant rows of the Post. Their own
/// row may remain only because the separate `user_id = me` branch is
/// unchanged, so an empty result and a result holding just that row are both
/// accepted; any row of another participant is not.
/// See `docs/plans/post-and-constellation-composer-plan.md` §4.7.
const _author = 'Uhroomgateauth1';
const _forwarder = 'Uhroomgatefwd01';
const _recipient = 'Uhroomgaterec01';

const _post = 'Bhroomgatepost01';
const _request = 'Bhroomgatereq001';

/// No participant row other than the viewer's own.
final _noRowsBeyondOwn = anyOf(isEmpty, equals({_recipient}));

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_ROOM_BLOCK_HASURA_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_room_hasura',
  );

  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }
  final dockerReachable = await IsolatedHasuraSession.isDockerAvailable();

  group('Room participants through Hasura with a block', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late AuthCase authCase;
    late IsolatedHasuraSession hasura;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      for (final id in [_author, _forwarder, _recipient]) {
        final name = switch (id) {
          _author => 'Alina Wade',
          _recipient => 'Rita Shore',
          _ => 'Ben Cook',
        };
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$name', 'pk-$id')
''');
      }
      // The Post: author -> forwarder -> recipient. The forward-edge trigger
      // admits both recipients as addressees.
      await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at)
VALUES ('$_post', '$_author', '', '', 0, 1, 1, false, now())
''');
      await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES
  ('Fhroomgateedge1', '$_post', '$_author', '$_forwarder'),
  ('Fhroomgateedge2', '$_post', '$_forwarder', '$_recipient')
''');
      // The Request with the same people admitted to its room.
      await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at)
VALUES ('$_request', '$_author', 'Request', '', 0, now())
''');
      await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES
  ('Fhroomgateedge3', '$_request', '$_author', '$_forwarder'),
  ('Fhroomgateedge4', '$_request', '$_forwarder', '$_recipient')
''');
      await writer.execute('''
INSERT INTO public.beacon_participant
  (id, beacon_id, user_id, role, status, room_access)
VALUES
  ('Phroomgatereqf1', '$_request', '$_forwarder', 0, 0, 3),
  ('Phroomgatereqr1', '$_request', '$_recipient', 0, 0, 3)
''');

      final jwtKeys = loadJwtKeysForHasuraPgTests();
      authCase = AuthCase(
        _NoopUserRepository(),
        _NoopInvitationRepository(),
        env: _authEnv(target.databaseEnv, jwtKeys),
        logger: Logger('PostRoomBlockHasuraPgTest'),
      );
      hasura = await IsolatedHasuraSession.start(
        databaseEnv: target.databaseEnv,
        jwtPublicPem: jwtKeys.publicKey,
      );
      await hasura.applyRepoMetadata();
    });

    setUp(() => writer.execute('TRUNCATE TABLE public.user_block'));

    tearDownAll(() async {
      try {
        await hasura.stop();
      } finally {
        await tearDownDisposablePgWriter(session: session);
      }
    });

    Future<Set<String>> participantsSeenBy(
      String viewer,
      String beaconId,
    ) async {
      final response = await _graphql(
        hasura,
        authCase.issueAccessToken(viewer).rawToken,
        '''
query {
  beacon_participant(where: {beacon_id: {_eq: "$beaconId"}}) { user_id }
}
''',
      );
      expect(response['errors'], isNull, reason: response.toString());
      final rows =
          (response['data']! as Map<String, dynamic>)['beacon_participant']
              as List<dynamic>;
      return {
        for (final row in rows)
          (row as Map<String, dynamic>)['user_id']! as String,
      };
    }

    Future<void> block(String blocker, String blocked) => writer.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$blocker', '$blocked', '$blocked')
''');

    test(
      'a shared Request still supplies its author name after blocking',
      () async {
        const observer = 'Uhroomgateobs01';
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$observer', 'Nora Lane', 'pk-$observer')
''');
        addTearDown(
          () => writer.execute(
            '''
DELETE FROM public."user" WHERE id = '$observer'
''',
          ),
        );
        await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('Fhroomgateedge5', '$_request', '$_forwarder', '$observer')
''');

        Future<Map<String, dynamic>> request() async {
          final response = await _graphql(
            hasura,
            authCase.issueAccessToken(observer).rawToken,
            '''
query {
  beacon_by_pk(id: "$_request") { access_level author { id display_name } }
  blocked_request_author: beacon_forward_edge(where: {
    beacon_id: {_eq: "$_request"}
    blocked_request_author_name: {_is_null: false}
  }, limit: 1) { blocked_request_author_name }
}
''',
          );
          expect(response['errors'], isNull, reason: response.toString());
          return response['data']! as Map<String, dynamic>;
        }

        final account = {'id': _author, 'display_name': 'Alina Wade'};
        final beforeBlock = await request();
        expect(beforeBlock['beacon_by_pk'], {
          'author': account,
          'access_level': 2,
        });
        expect(beforeBlock['blocked_request_author'], isEmpty);

        // A block from the author does not disclose their name to the viewer.
        await block(_author, observer);
        final authorBlocked = await request();
        expect(authorBlocked['beacon_by_pk'], isNull);
        expect(authorBlocked['blocked_request_author'], isEmpty);
        await writer.execute('DELETE FROM public.user_block');

        await block(observer, _author);
        final afterBlock = await request();
        await _captureNameWire('author', {
          'before': beforeBlock,
          'after': afterBlock,
        });
        expect(afterBlock['beacon_by_pk'], isNull);
        expect(afterBlock['blocked_request_author'], [
          {'blocked_request_author_name': 'Alina Wade'},
        ]);
      },
    );

    test(
      'a direct sent forward still supplies the blocked account name',
      () async {
        Future<Map<String, dynamic>> history() async {
          final response = await _graphql(
            hasura,
            authCase.issueAccessToken(_forwarder).rawToken,
            '''
query {
  beacon_forward_edge(where: {
    beacon_id: {_eq: "$_request"}
    sender: {id: {_is_null: false}}
    recipient: {id: {_is_null: false}}
  }) { id sender { id display_name } recipient { id display_name } cancelled_at }
  blocked_sent_edges: beacon_forward_edge(where: {
    beacon_id: {_eq: "$_request"}
    blocked_recipient_name: {_is_null: false}
  }) {
    id
    recipient_id
    blocked_recipient_name
    sender { id display_name }
    cancelled_at
  }
}
''',
          );
          expect(response['errors'], isNull, reason: response.toString());
          return response['data']! as Map<String, dynamic>;
        }

        final beforeBlock = await history();
        expect(
          beforeBlock['beacon_forward_edge'],
          anyElement(
            containsPair(
              'recipient',
              {'id': _recipient, 'display_name': 'Rita Shore'},
            ),
          ),
        );
        expect(beforeBlock['blocked_sent_edges'], isEmpty);
        await block(_forwarder, _recipient);
        await writer.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$_request' AND sender_id = '$_forwarder'
  AND recipient_id = '$_recipient'
''');
        final afterBlock = await history();
        await _captureNameWire('direct', {
          'before': beforeBlock,
          'after': afterBlock,
        });
        expect(afterBlock['blocked_sent_edges'], [
          allOf(
            containsPair('recipient_id', _recipient),
            containsPair('blocked_recipient_name', 'Rita Shore'),
            containsPair('cancelled_at', isA<String>()),
          ),
        ]);
      },
    );

    test('Hasura accepts the repository metadata without dropping objects', () {
      return hasura.assertMetadataConsistent();
    });

    test(
      'without a block the Post member reads the other participants',
      () async {
        expect(
          await participantsSeenBy(_recipient, _post),
          equals({_forwarder, _recipient}),
        );
      },
    );

    test('the Post member loses the other participants when the author blocks '
        'them', () async {
      await block(_author, _recipient);

      expect(
        await participantsSeenBy(_recipient, _post),
        _noRowsBeyondOwn,
      );
    });

    test('the Post member loses the other participants when they block the '
        'author', () async {
      await block(_recipient, _author);

      expect(
        await participantsSeenBy(_recipient, _post),
        _noRowsBeyondOwn,
      );
    });

    test(
      'the forwarder keeps reading the Post participants after the block',
      () async {
        await block(_author, _recipient);

        expect(
          await participantsSeenBy(_forwarder, _post),
          equals({_forwarder, _recipient}),
        );
      },
    );

    test(
      'the author keeps reading the Post participants after the block',
      () async {
        await block(_author, _recipient);

        expect(
          await participantsSeenBy(_author, _post),
          equals({_forwarder, _recipient}),
        );
      },
    );

    for (final (label, blocker, blocked) in [
      ('the author blocks the member', _author, _recipient),
      ('the member blocks the author', _recipient, _author),
    ]) {
      test('the Request member still reads the other participants when '
          '$label', () async {
        await block(blocker, blocked);

        expect(
          await participantsSeenBy(_recipient, _request),
          equals({_forwarder, _recipient}),
        );
      });
    }
  }, skip: dockerReachable ? false : 'Docker not available');
}

Future<void> _captureNameWire(String name, Object? result) async {
  final directory = Platform.environment['TENTURA_NAME_WIRE_DIR'];
  if (directory != null) {
    await File('$directory/$name.json').writeAsString(jsonEncode(result));
  }
}

Future<Map<String, dynamic>> _graphql(
  IsolatedHasuraSession hasura,
  String jwt,
  String query,
) async {
  final response = await http.post(
    Uri.parse('${hasura.baseUrl}/v1/graphql'),
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $jwt',
    },
    body: jsonEncode({'query': query}),
  );
  return jsonDecode(response.body) as Map<String, dynamic>;
}

final class _NoopUserRepository implements UserRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _NoopInvitationRepository implements InvitationRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Env _authEnv(Env base, ({String publicKey, String privateKey}) jwtKeys) => Env(
  environment: base.environment,
  pgHost: base.pgHost,
  pgPort: base.pgPort,
  pgDatabase: base.pgDatabase,
  pgUsername: base.pgUsername,
  pgPassword: base.pgPassword,
  printEnv: false,
  isDebugModeOn: false,
  publicKey: jwtKeys.publicKey,
  privateKey: jwtKeys.privateKey,
);
