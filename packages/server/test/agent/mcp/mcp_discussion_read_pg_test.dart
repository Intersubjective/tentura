@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../token/oauth_token_pg_fixture.dart' show tokenHash;
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _authorName = 'Anna Kim';
const _memberName = 'Jo Patel';
const _question = 'Where should we meet?';

Future<void> main() => McpPgFixture.register('discussion_read', (fixture) {
  late McpPgFixture harness;
  late PeopleReadPgFixture data;
  late String author;
  late String member;
  late String request;

  setUp(() async {
    harness = fixture();
    data = PeopleReadPgFixture(harness);
    author = await data.createUser(_authorName);
    member = await data.createUser(_memberName);
    request = await data.createRequest(author, 'Move the community desk');
  });

  Future<String> token(String viewer) =>
      data.token(viewer, scopes: ['discussions.read']);

  Future<http.Response> call(
    String bearer, {
    String? id,
    String? scope = 'discussion',
    int? limit,
    String? cursor,
  }) => callPeopleReadTool(harness, bearer, 'tentura_discussion_read', {
    'request_id': id ?? request,
    'scope': ?scope,
    'limit': ?limit,
    'cursor': ?cursor,
  });

  Future<List<JsonObject>> items(
    String bearer, {
    String scope = 'discussion',
  }) async =>
      jsonRows(readToolOutput(await call(bearer, scope: scope))['items']);

  Future<void> address(String id, String recipient, {bool declined = false}) =>
      harness.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id, recipient_rejected)
VALUES (@id, @author, @recipient, @declined)
''',
        {
          'id': id,
          'author': author,
          'recipient': recipient,
          'declined': declined,
        },
      );

  Future<void> admit(String user) => harness.oauth.query(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @user, @role, @access)
''',
    {
      'id': request,
      'user': user,
      'role': BeaconParticipantRoleBits.helper,
      'access': RoomAccessBits.admitted,
    },
  );

  Future<List<String>> seen(String id) async {
    final rows = await harness.oauth.query(
      '''
SELECT 'room:' || to_jsonb(r)::text FROM public.beacon_room_seen r
WHERE user_id = @member AND beacon_id = @id
UNION ALL
SELECT 'field:' || to_jsonb(f)::text FROM public.beacon_field_seen f
WHERE user_id = @member AND beacon_id = @id
ORDER BY 1
''',
      {'member': member, 'id': id},
    );
    return [for (final row in rows) row.single! as String];
  }

  test(
    'reading the first page of a Post creates no room or Field receipt',
    () async {
      final post = generateId('B');
      final root = generateId('M');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@id, @author, '', '', 1, 0, 1, false, now())
''',
        {'id': post, 'author': author},
      );
      await address(post, member);
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @id, @author, 'A shared Post')
''',
        {'root': root, 'id': post, 'author': author},
      );
      await harness.oauth.query(
        'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @id',
        {'root': root, 'id': post},
      );
      expect(await seen(post), isEmpty);
      final page = readToolOutput(await call(await token(member), id: post));
      expect(page['items'], [
        allOf(
          containsPair('id', root),
          containsPair(
            'body',
            readText('A shared Post', by: 'other', author: _authorName),
          ),
        ),
      ]);
      expect(await seen(post), isEmpty);
    },
  );

  group('Request conversations', () {
    late String lobby;
    late String own;
    late String other;
    late String question;

    setUp(() async {
      await address(request, member);
      await admit(member);
      lobby = generateId('C');
      own = generateId('M');
      other = generateId('M');
      question = generateId('M');
      await harness.oauth.query(
        '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published, published_at, source, ordering)
VALUES (@lobby, @id, 7, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
        {'lobby': lobby, 'id': request, 'author': author},
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body, thread_item_id)
VALUES (@own, @id, @member, 'I can help', NULL),
       (@other, @id, @author, '<b>hi</b>', NULL),
       (@question, @id, @author, @body, @lobby)
''',
        {
          'id': request,
          'author': author,
          'member': member,
          'own': own,
          'other': other,
          'question': question,
          'body': _question,
          'lobby': lobby,
        },
      );
    });

    for (final scope in ['discussion', 'questions']) {
      test(
        'an admitted member reading $scope creates no room or Field receipt',
        () async {
          final bearer = await token(member);
          expect(await seen(request), isEmpty);
          final rows = await items(bearer, scope: scope);
          expect(
            _ids(rows),
            unorderedEquals(scope == 'discussion' ? [own, other] : [question]),
          );
          expect(await seen(request), isEmpty);
        },
      );
    }

    test(
      'reading either scope preserves both room cursors and the Field row',
      () async {
        final params = {'id': request, 'member': member};
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, thread_item_id, last_seen_at)
VALUES (@member, @id, NULL, '2020-01-01Z'), (@member, @id, @lobby, '2020-02-01Z')
''',
          {...params, 'lobby': lobby},
        );
        await harness.oauth.query(
          'INSERT INTO public.beacon_field_seen (user_id, beacon_id) VALUES (@member, @id)',
          params,
        );
        final bearer = await token(member);
        final before = await seen(request);
        expect(before, hasLength(3));
        for (final scope in ['discussion', 'questions']) {
          expect(await items(bearer, scope: scope), isNotEmpty);
          expect(await seen(request), before, reason: scope);
        }
      },
    );

    test(
      'a member receives every discussion body as attributed untrusted plain text',
      () async {
        final rows = await items(await token(member));
        expect(
          rows,
          unorderedEquals([
            allOf(
              containsPair('id', own),
              containsPair(
                'body',
                readText('I can help', by: 'self', author: _memberName),
              ),
            ),
            allOf(
              containsPair('id', other),
              containsPair(
                'body',
                readText('hi', by: 'other', author: _authorName),
              ),
            ),
          ]),
        );
      },
    );

    test('each scope returns only its own message IDs', () async {
      final bearer = await token(member);
      expect(_ids(await items(bearer)), unorderedEquals([own, other]));
      expect(_ids(await items(bearer, scope: 'questions')), [question]);
    });

    for (final (audience, level) in [
      ('addressed', 2),
      ('declined', 1),
      ('unaddressed', 0),
      ('blocked', 0),
    ]) {
      test(
        'Questions respect the access level for $audience non-members',
        () async {
          final viewer = await data.createUser('Lee Morgan');
          if (audience != 'unaddressed') {
            await address(request, viewer, declined: audience == 'declined');
          }
          if (audience == 'blocked') {
            await harness.oauth.query(
              '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@author, @viewer, @author)
''',
              {'author': author, 'viewer': viewer},
            );
          }
          final levels = await harness.oauth.query(
            '''
SELECT access, public.beacon_effective_admission(@id, @viewer)
FROM public.questions_access_levels(@id, ARRAY[@viewer]::text[])
''',
            {'id': request, 'viewer': viewer},
          );
          expect(levels.single, [level, false]);
          final bearer = await token(viewer);
          final response = await call(bearer, scope: 'questions');
          if (level > 0) {
            expect(readToolOutput(response)['items'], [
              allOf(
                containsPair('id', question),
                containsPair(
                  'body',
                  readText(_question, by: 'other', author: _authorName),
                ),
              ),
            ]);
            _invalid(await call(bearer));
          } else {
            _invalid(response);
          }
        },
      );
    }

    test(
      'a stranger cannot distinguish a private discussion from a missing Request',
      () async {
        final bearer = await token(await data.createUser('Stranger'));
        final hidden = await call(bearer);
        final missing = await call(bearer, id: const Uuid().v4());
        expect(_invalid(hidden), _invalid(missing));
      },
    );

    test(
      'a grant without discussions.read receives an HTTP scope challenge',
      () async {
        final denied = await call(await data.token(member));
        expect(denied.statusCode, 403, reason: denied.body);
        final challenge = denied.headers['www-authenticate'];
        expect(challenge, startsWith('Bearer '));
        expect(challenge, contains('error="insufficient_scope"'));
        expect(challenge, contains('scope="discussions.read"'));
        requireNoRpcResult(denied);
      },
    );

    for (final limit in [0, 101]) {
      test('rejects a page limit of $limit as invalid params', () async {
        _invalid(await call(await token(member), limit: limit));
      });
    }
    for (final scope in ['items', null]) {
      test(
        'rejects ${scope ?? 'an omitted'} scope as invalid params',
        () async {
          _invalid(await call(await token(member), scope: scope));
        },
      );
    }

    test(
      'poll options and counts match the app after the viewer votes',
      () async {
        final room = getIt<BeaconRoomCase>();
        final message = await room.createPoll(
          beaconId: request,
          userId: author,
          question: 'Which day?',
          variants: ['Monday', 'Tuesday'],
        );
        final created = _state(message, 'pollDataJson');
        final choice = jsonRows(created['variants']).first['id']! as String;
        await getIt<PollingCase>().create(
          authorId: member,
          pollingId: created['id']! as String,
          variantIds: [choice],
        );
        final app = await room.listMessages(beaconId: request, userId: member);
        final poll = _state(_message(app, message['id']), 'pollDataJson');
        expect(poll['totalVotes'], 1);
        final variants = jsonRows(poll['variants']);
        expect(variants.map((v) => v['votesCount']), unorderedEquals([0, 1]));
        final row = _message(await items(await token(member)), message['id']);
        final actual = row['poll']! as JsonObject;
        expect(
          actual['question'],
          readText(poll['question']! as String, by: 'other'),
        );
        expect(
          actual['variants'],
          unorderedEquals([
            for (final v in variants)
              allOf(
                containsPair('id', v['id']),
                containsPair(
                  'description',
                  readText(v['description']! as String, by: 'other'),
                ),
                containsPair('votesCount', v['votesCount']),
              ),
          ]),
        );
        // Compare all other state exposed by the app, including the viewer's vote.
        for (final key in poll.keys.where(
          (k) => k != 'question' && k != 'variants',
        )) {
          expect(actual, containsPair(key, poll[key]));
        }
      },
    );

    test(
      'open and selected partner asks match the app baton statuses',
      () async {
        final partner = await data.createUser('Sam Rivera');
        await admit(partner);
        final batons = getIt<RoomBatonCase>();
        final open = await batons.create(
          actorId: author,
          beaconId: request,
          text: 'Who can drive?',
          candidates: [(userId: member, tier: 1)],
        );
        final selected = await batons.create(
          actorId: author,
          beaconId: request,
          text: 'Who can lift the desk?',
          candidates: [(userId: member, tier: 1)],
        );
        await batons.respond(
          actorId: member,
          batonId: selected.id,
          canHelp: true,
          partnerUserId: partner,
        );
        await batons.partnerRespond(
          actorId: partner,
          batonId: selected.id,
          inviterUserId: member,
          accept: true,
        );
        await batons.select(
          actorId: author,
          batonId: selected.id,
          userId: member,
        );
        final app = await getIt<BeaconRoomCase>().listMessages(
          beaconId: request,
          userId: member,
        );
        final statuses = {
          for (final ask in [open, selected])
            ask.messageId: _state(
              _message(app, ask.messageId),
              'batonDataJson',
            )['status'],
        };
        expect(statuses, {
          open.messageId: 'collecting',
          selected.messageId: 'taken',
        });
        final rows = await items(await token(member));
        for (final MapEntry(key: id, value: status) in statuses.entries) {
          expect(_message(rows, id)['baton'], containsPair('status', status));
        }
      },
    );
  });

  group('Discussion history', () {
    late List<String> newestFirst;
    late String bearer;
    setUp(() async {
      await admit(member);
      bearer = await token(member);
      final messages = await harness.oauth.query(
        '''
WITH inserted AS (
  INSERT INTO public.beacon_room_message (beacon_id, author_id, body, created_at)
  SELECT @id, @author, 'Note ' || n, now() - n * interval '1 minute'
  FROM generate_series(1, 101) n RETURNING id, created_at
)
SELECT id FROM inserted ORDER BY created_at DESC
''',
        {'id': request, 'author': author},
      );
      newestFirst = [for (final row in messages) row.single! as String];
      expect(newestFirst, hasLength(101));
    });

    test(
      'a page of 100 and its cursor cover 101 messages once, newest first',
      () async {
        final first = readToolOutput(await call(bearer, limit: 100));
        final ids = _ids(jsonRows(first['items']));
        expect(ids, orderedEquals(newestFirst.take(100)));
        final cursor = _cursor(first);
        final last = readToolOutput(
          await call(bearer, limit: 100, cursor: cursor),
        );
        final lastIds = _ids(jsonRows(last['items']));
        expect(lastIds, [newestFirst.last]);
        final allIds = [...ids, ...lastIds];
        expect(allIds.toSet(), hasLength(allIds.length), reason: 'No repeats');
        expect(allIds.toSet(), equals(newestFirst.toSet()));
        expect(last, containsPair('nextCursor', isNull));
      },
    );

    test('omitting the limit returns 50 messages newest first', () async {
      final first = readToolOutput(await call(bearer));
      expect(
        _ids(jsonRows(first['items'])),
        orderedEquals(newestFirst.take(50)),
      );
      _cursor(first);
    });

    test(
      'a history cursor rejects tampering and reuse by another grant',
      () async {
        await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
        final otherBearer = await token(member);
        final grants = await harness.oauth.query(
          '''
SELECT DISTINCT f.grant_id
FROM public.agent_token t
JOIN public.agent_token_family f ON f.id = t.family_id
JOIN public.agent_grant g ON g.id = f.grant_id
WHERE g.user_id = @member AND t.token_hash IN (@first, @second)
''',
          {
            'member': member,
            'first': tokenHash(bearer),
            'second': tokenHash(otherBearer),
          },
        );
        expect(grants, hasLength(2), reason: 'One distinct grant per bearer');
        final otherPage = readToolOutput(await call(otherBearer, limit: 1));
        expect(_ids(jsonRows(otherPage['items'])), [newestFirst.first]);
        final cursor = _cursor(readToolOutput(await call(bearer, limit: 1)));
        final altered = '${cursor[0] == 'A' ? 'B' : 'A'}${cursor.substring(1)}';
        _invalid(await call(bearer, limit: 1, cursor: altered));
        _invalid(await call(otherBearer, limit: 1, cursor: cursor));
        final next = readToolOutput(
          await call(bearer, limit: 1, cursor: cursor),
        );
        expect(_ids(jsonRows(next['items'])), [
          newestFirst[1],
        ]);
      },
    );
  });
});

Iterable<Object?> _ids(List<JsonObject> rows) => rows.map((row) => row['id']);

JsonObject _message(List<JsonObject> rows, Object? id) =>
    rows.singleWhere((row) => row['id'] == id);

JsonObject _state(JsonObject message, String field) =>
    jsonDecode(message[field]! as String) as JsonObject;

String _cursor(JsonObject page) {
  expect(page['nextCursor'], allOf(isA<String>(), isNotEmpty));
  return page['nextCursor']! as String;
}

Object? _invalid(http.Response response) {
  expectMcpError(response, -32602);
  final error = (jsonDecode(response.body) as JsonObject)['error'];
  expect(error, containsPair('message', 'Invalid params'));
  return error;
}
