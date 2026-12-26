@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_beacon_room.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_participant_status_bits.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'dev_login_test_support.dart' show requestDevLogin;
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _tool = 'dev_participant_blocked';

Future<void> main() => DevPuppetPgFixture.register('blocked', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test(
    'the author blocks only the selected participant and reads the new status',
    () async {
      final db = fixture();
      final author = (await addMcpPuppet(db, 'author')).user;
      final helper = (await addMcpPuppet(db, 'helper')).user;
      final peer = (await addMcpPuppet(db, 'peer')).user;
      final request = await _seedBeacon(db, author);
      final otherRequest = await _seedBeacon(db, author);
      await _addParticipant(db, request, helper);
      await _addParticipant(db, request, peer);
      await _addParticipant(db, otherRequest, helper);
      // An active, acknowledged offer keeps this helper relevant to closure.
      await db.query(
        '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, stake_state)
VALUES (@request, @helper, 'I can help', 2)
''',
        {'request': request, 'helper': helper},
      );
      await db.query(
        '''
INSERT INTO public.beacon_help_offer_coordination
  (offer_beacon_id, offer_user_id, author_user_id, response_type)
VALUES (@request, @helper, @author, 0)
''',
        {'request': request, 'helper': helper, 'author': author},
      );
      final query = QueryBeaconRoom();
      final api = GraphQL(
        GraphQLSchema(
          queryType: GraphQLObjectType('query_root', null)
            ..fields.add(query.beaconParticipantList),
        ),
      );
      Future<Map<dynamic, dynamic>> readTarget() async {
        final result =
            await api.parseAndExecute(
                  r'''
query BeaconParticipantList($id: String!) {
  __typename
  BeaconParticipantList(beaconId: $id) {
    __typename id beaconId userId userTitle userHandle userHasPicture
    userPicHeight userPicWidth userBlurHash userImageId role status roomAccess
    offerNote nextMoveText nextMoveStatus nextMoveSource linkedMessageId
    lastSeenRoomAt opened helpType roleLabel broughtById
    broughtBy { __typename userId displayName }
    broughtHow createdAt updatedAt
  }
}
''',
                  variableValues: {'id': request},
                  globalVariables: {
                    kGlobalInputQueryJwt: JwtEntity(sub: author),
                  },
                )
                as Map;
        return (result['BeaconParticipantList'] as List)
            .cast<Map<dynamic, dynamic>>()
            .singleWhere((row) => row['userId'] == helper);
      }

      final before = await _participants(db);
      final targetBefore = await readTarget();
      expect(
        targetBefore,
        allOf(
          containsPair('beaconId', request),
          containsPair('userId', helper),
          containsPair('status', BeaconParticipantStatusBits.committed),
          containsPair('roomAccess', RoomAccessBits.admitted),
        ),
      );
      final room = getIt<BeaconRoomCase>();
      final scopeBefore = await _roomScopeCounts(db, request);
      expect(scopeBefore, [0, 0, 0]);

      final response = await _block(router, author, request, helper);
      final targetAfter = await readTarget();
      // Pass the actual author's response downstream even on the red baseline,
      // where the unavailable fixture leaves the participant committed.
      if (Platform.environment['TENTURA_TEST_BLOCKED_WIRE_CAPTURE']
          case final String path) {
        await File(path).writeAsString(
          jsonEncode({
            'author': author,
            'before': targetBefore,
            'after': targetAfter,
          }),
        );
      }
      final result = requireResult(response);
      expect(result['isError'], isNot(true), reason: response.body);
      expect(result['structuredContent'], {
        'request_id': request,
        'user_id': helper,
      });
      expect(await _participants(db), {
        ...before,
        (request, helper): (7, RoomAccessBits.admitted),
      });
      expect(
        targetAfter,
        allOf(
          containsPair('beaconId', request),
          containsPair('userId', helper),
          containsPair('status', 7),
          containsPair('roomAccess', RoomAccessBits.admitted),
        ),
      );

      expect(await _roomScopeCounts(db, request), scopeBefore);
      expect(
        (await room.listThreads(
          beaconId: request,
          userId: author,
        )).map((row) => row.threadKind),
        ['general'],
      );
      final itemId = generateId('CI');
      await expectLater(
        room.createMessage(
          beaconId: request,
          userId: author,
          body: 'Thread probe',
          threadItemId: itemId,
        ),
        throwsA(isA<DiscussionScopeDisabledException>()),
      );
      await expectLater(
        db.query(
          '''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id)
VALUES (@request, @author, 'Thread probe', @item)
''',
          {'request': request, 'author': author, 'item': itemId},
        ),
        throwsA(
          isA<ServerException>()
              .having((error) => error.code, 'SQLSTATE', '23514')
              .having(
                (error) => error.message,
                'message',
                'discussion_scope_disabled',
              ),
        ),
      );
      expect(await _roomScopeCounts(db, request), scopeBefore);
    },
  );

  for (final (label, key, code) in [
    (
      'a test account that does not own the Request',
      'non-author',
      'not_author',
    ),
    ('an ordinary account acting on its own Request', 'ordinary-actor', null),
    ('an ordinary account as the target participant', 'ordinary-target', null),
    ('an unknown Request ID', 'unknown', 'request_not_found'),
    ('a Post ID', 'post', 'request_not_found'),
    (
      'a test account without a participant row',
      'non-participant',
      'participant_not_found',
    ),
  ]) {
    test('refuses $label without changing participant rows', () async {
      final db = fixture();
      final author = key == 'ordinary-actor'
          ? await db.createUser()
          : (await addMcpPuppet(db, '$key-author')).user;
      final helper = key == 'ordinary-target'
          ? await db.createUser()
          : (await addMcpPuppet(db, '$key-helper')).user;
      final request = await _seedBeacon(db, author);
      await _addParticipant(db, request, helper);
      final actor = key == 'non-author' ? helper : author;
      final target = key == 'non-participant'
          ? (await addMcpPuppet(db, '$key-outsider')).user
          : helper;
      final requested = switch (key) {
        'unknown' => generateId('B'),
        'post' => await _seedBeacon(db, author, kind: BeaconKind.post),
        _ => request,
      };
      if (key == 'post') {
        // A real participant row on the Post must not make it a Request.
        await _addParticipant(db, requested, helper);
      }
      final before = await _participantSnapshot(db);
      final response = await _block(router, actor, requested, target);
      expect(await _participantSnapshot(db), before);
      if (code == null) {
        // notPuppet is a domain refusal, not an operator refusal
        // code. Compare both inputs with the existing dev operator tool's
        // public response for precisely the same ordinary account.
        final ordinary = key == 'ordinary-actor' ? actor : target;
        await expectPrincipalRefusal(
          db.resolvePrincipal(ordinary),
          'notPuppet',
        );
        final reference = await requestDevLogin(router, ordinary);
        requireRpcError(reference, -32602);
        requireRpcError(response, -32602);
        expect(jsonDecode(response.body), jsonDecode(reference.body));
        expect(await _participantSnapshot(db), before);
        // The router can refuse an ordinary actor even if the tool is not
        // registered. Demonstrate that this tool accepts a valid caller.
        final puppet = (await addMcpPuppet(db, '$key-control')).user;
        final control = await _seedBeacon(db, puppet);
        final participant = (await addMcpPuppet(
          db,
          '$key-control-helper',
        )).user;
        await _addParticipant(db, control, participant);
        final accepted = await _block(router, puppet, control, participant);
        expect(requireResult(accepted)['structuredContent'], {
          'request_id': control,
          'user_id': participant,
        });
      } else {
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        expect(toolErrorDetails(result), containsPair('code', code));
      }
    });
  }
});

Future<http.Response> _block(
  DevMcpRouterFixture router,
  String actor,
  String request,
  String helper,
) => router.call(_tool, {
  'act_as': actor,
  'request_id': request,
  'user_id': helper,
});

Future<String> _seedBeacon(
  DevPuppetPgFixture db,
  String author, {
  BeaconKind kind = BeaconKind.request,
}) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, is_discoverable)
VALUES (@id, @author, @title, '', @kind, 0, now(), false)
''',
    {
      'id': id,
      'author': author,
      'kind': kind.value,
      'title': kind == BeaconKind.post ? '' : 'Garden cleanup',
    },
  );
  return id;
}

Future<void> _addParticipant(
  DevPuppetPgFixture db,
  String request,
  String helper,
) async {
  await db.query(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @helper, @role, @status, @access)
''',
    {
      'request': request,
      'helper': helper,
      'role': BeaconParticipantRoleBits.helper,
      'status': BeaconParticipantStatusBits.committed,
      'access': RoomAccessBits.admitted,
    },
  );
}

Future<List<Object?>> _participantSnapshot(DevPuppetPgFixture db) async => [
  for (final row in await db.query('''
SELECT to_jsonb(p)::text FROM public.beacon_participant p ORDER BY id
'''))
    row.single,
];

Future<Map<(String, String), (int, int)>> _participants(
  DevPuppetPgFixture db,
) async => {
  for (final row in await db.query(
    'SELECT beacon_id, user_id, status, room_access FROM public.beacon_participant',
  ))
    (row[0]! as String, row[1]! as String): (row[2]! as int, row[3]! as int),
};

Future<List<Object?>> _roomScopeCounts(
  DevPuppetPgFixture db,
  String request,
) async => (await db.query(
  '''
SELECT
  (SELECT count(*) FROM public.coordination_item WHERE beacon_id = @request),
  (SELECT count(*) FROM public.beacon_room_message WHERE beacon_id = @request AND thread_item_id IS NOT NULL),
  (SELECT count(*) FROM public.beacon_room_seen WHERE beacon_id = @request AND thread_item_id IS NOT NULL)
''',
  {'request': request},
)).single.toList();
