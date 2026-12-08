@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _title = 'Move the community desk';
const _description = 'Carry a desk to the library';
const _helperName = 'Sam Rivera';
const _message = 'The moving van is booked.';
const _question = 'Is there a loading zone at the library?';
const _discussionScopes = ['tentura.read', 'discussions.read'];

enum _Role { author, helper, forwarded, stranger }

Future<void> main() => McpPgFixture.register('request_get', (fixture) {
  group('Request details', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late Map<_Role, String> viewers;
    late String request;
    late String lobby;
    late Map<String, String> offers;

    setUpAll(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewers = {
        _Role.author: await data.createUser('Anna Kim'),
        _Role.helper: await data.createUser(_helperName),
        _Role.forwarded: await data.createUser('Jo Patel'),
        _Role.stranger: await data.createUser('Lee Morgan'),
      };
      final author = viewers[_Role.author]!;
      final helper = viewers[_Role.helper]!;
      request = await data.createRequest(author, _title);
      lobby = generateId('C');
      offers = {
        await data.createUser('Van driver'): 'I can bring moving blankets.',
        await data.createUser('Desk builder'): 'I can take the desk apart.',
      };

      await harness.oauth.query(
        'UPDATE public.beacon SET description = @description WHERE id = @id',
        {'id': request, 'description': _description},
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @helper, @role, @access)
''',
        {
          'id': request,
          'helper': helper,
          'role': BeaconParticipantRoleBits.helper,
          'access': RoomAccessBits.admitted,
        },
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @recipient)
''',
        {
          'id': request,
          'author': author,
          'recipient': viewers[_Role.forwarded],
        },
      );
      await harness.oauth.query(
        '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published,
   published_at, source, ordering)
VALUES (@lobby, @id, 7, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
        {'lobby': lobby, 'id': request, 'author': author},
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id)
VALUES (@id, @helper, @message, NULL), (@id, @author, @question, @lobby)
''',
        {
          'id': request,
          'helper': helper,
          'message': _message,
          'author': author,
          'question': _question,
          'lobby': lobby,
        },
      );
      for (final MapEntry(key: offerer, value: message) in offers.entries) {
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status, offer_kind)
VALUES (@id, @offerer, @message, 0, 0)
''',
          {'id': request, 'offerer': offerer, 'message': message},
        );
      }
      await data.voteFor(author, offers.keys.first);
    });

    Future<http.Response> call(String token, {String? id}) =>
        callPeopleReadTool(
          harness,
          token,
          'tentura_request_get',
          {'request_id': id ?? request},
        );

    Future<JsonObject> detail(_Role role, {List<String>? scopes}) async {
      final token = await data.token(
        viewers[role]!,
        scopes: scopes ?? _discussionScopes,
      );
      return readToolOutput(await call(token));
    }

    Future<String> assessFamiliarity(String token, String offerer) async {
      final assessment = readToolOutput(
        await callPeopleReadTool(
          harness,
          token,
          'tentura_candidate_assess',
          {'request_id': request, 'user_id': offerer},
        ),
      );
      final familiarity = assessment['familiarity'];
      expect(familiarity, isA<String>());
      return familiarity! as String;
    }

    for (final role in _Role.values) {
      test('matches the GraphQL view for the ${role.name}', () async {
        final viewer = viewers[role]!;
        // The computed field in the app's Hasura beacon permission.
        final allowed = await harness.oauth.query(
          '''
SELECT public.beacon_get_can_read_content(
  b, json_build_object('x-hasura-user-id', CAST(@viewer AS text))
)
FROM public.beacon b WHERE b.id = @id
''',
          {'viewer': viewer, 'id': request},
        );
        final readable = role != _Role.stranger;
        expect(allowed.single.single, readable);

        final gql = await _graphQlView(
          harness,
          viewer: viewer,
          id: request,
          lobby: lobby,
          roomMember: role == _Role.author || role == _Role.helper,
          authorView: role == _Role.author,
        );
        final token = await data.token(viewer, scopes: _discussionScopes);
        if (!readable) {
          expect(gql, isNull);
          _expectUnavailable(await call(token));
          return;
        }

        expect(
          gql,
          containsPair('title', _title),
          reason: 'The GraphQL reference must expose the seeded Request',
        );
        final expectedView = gql!;
        if (expectedView.containsKey('offers')) {
          final visibleOffers = jsonRows(expectedView['offers']);
          expect(visibleOffers, isNotEmpty);
          expectedView['offers'] = [
            for (final offer in visibleOffers)
              {
                ...offer,
                'assessment': {
                  'familiarity': await assessFamiliarity(
                    token,
                    (offer['user']! as JsonObject)['id']! as String,
                  ),
                },
              },
          ];
        }
        final view = _unwrapObject(readToolOutput(await call(token)));
        expect(view.keys, unorderedEquals(expectedView.keys));
        for (final MapEntry(:key, :value) in expectedView.entries) {
          expect(
            view[key],
            value is List<Object?> ? unorderedEquals(value) : value,
            reason: key,
          );
        }
      });
    }

    test(
      'a stranger sees the same error for private and missing Requests',
      () async {
        final token = await data.token(viewers[_Role.stranger]!);
        final hidden = await call(token);
        final missing = await call(token, id: const Uuid().v4());

        expect(_expectUnavailable(hidden), _expectUnavailable(missing));
      },
    );

    test('the author sees members and each pending offer assessment', () async {
      final token = await data.token(viewers[_Role.author]!);
      final expectedFamiliarities = {
        for (final offerer in offers.keys)
          offerer: await assessFamiliarity(token, offerer),
      };

      final output = readToolOutput(await call(token));
      expect(
        jsonRows(output['members']),
        contains(
          allOf(
            containsPair('id', viewers[_Role.helper]),
            containsPair('displayName', readText(_helperName)),
          ),
        ),
      );
      expect(
        jsonRows(output['offers']),
        unorderedEquals([
          for (final MapEntry(key: offerer, value: message) in offers.entries)
            allOf(
              containsPair('user', containsPair('id', offerer)),
              containsPair('message', readText(message)),
              containsPair(
                'assessment',
                containsPair('familiarity', expectedFamiliarities[offerer]),
              ),
            ),
        ]),
      );
    });

    test(
      'a member with discussions.read sees messages and Questions',
      () async {
        final output = await detail(_Role.helper);

        expect(
          jsonRows(output['messages']),
          contains(
            allOf(
              containsPair('authorId', viewers[_Role.helper]),
              containsPair('body', readText(_message)),
            ),
          ),
        );
        expect(
          jsonRows(output['questions']),
          contains(containsPair('body', readText(_question))),
        );
      },
    );

    test(
      'a member without discussions.read receives no message text',
      () async {
        final output = await detail(_Role.helper, scopes: ['tentura.read']);

        expect(output, containsPair('id', request));
        expect(output, isNot(contains('messages')));
        expect(jsonEncode(output), isNot(contains(_message)));
      },
    );

    test('a member without discussions.read receives no Questions', () async {
      final output = await detail(_Role.helper, scopes: ['tentura.read']);

      expect(output, containsPair('id', request));
      expect(output, isNot(contains('questions')));
      expect(jsonEncode(output), isNot(contains(_question)));
    });
  });
});

Object? _expectUnavailable(http.Response response) {
  expectMcpError(response, -32602);
  final error = (jsonDecode(response.body) as JsonObject)['error'];
  expect(error, containsPair('message', 'Invalid params'));
  return error;
}

Future<JsonObject?> _graphQlView(
  McpPgFixture harness, {
  required String viewer,
  required String id,
  required String lobby,
  required bool roomMember,
  required bool authorView,
}) async {
  final jwt = getIt<AuthCase>().issueAccessToken(viewer).rawToken;
  Future<JsonObject> query(String document, JsonObject variables) async {
    final oauth = harness.oauth;
    final response = await oauth.api(
      Request(
        'POST',
        Uri.parse(oauth.origin).resolve('/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $jwt',
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    final decoded = jsonDecode(body) as JsonObject;
    expect(decoded, isNot(contains('errors')), reason: body);
    return decoded['data']! as JsonObject;
  }

  final summary = await query(
    r'''
query RequestDetail($id: String!, $roomMember: Boolean!, $authorView: Boolean!) {
  request: beaconChildPreview(beaconId: $id) { id: beaconId title description }
  lobby: BeaconLobbyAccess(beaconId: $id) { canRead }
  members: BeaconParticipantList(beaconId: $id) @include(if: $roomMember) {
    id: userId displayName: userTitle
  }
  messages: RoomMessageList(beaconId: $id) @include(if: $roomMember) {
    id body authorId
  }
  offers: helpOffersWithCoordination(id: $id) @include(if: $authorView) {
    message user { id displayName }
  }
}
''',
    {'id': id, 'roomMember': roomMember, 'authorView': authorView},
  );
  final request = summary['request'] as JsonObject?;
  if (request == null) return null;

  final lobbyAccess = summary['lobby']! as JsonObject;
  return {
    ...request,
    for (final section in ['members', 'messages', 'offers'])
      if (summary.containsKey(section)) section: summary[section],
    if (lobbyAccess['canRead'] == true)
      ...(await query(
        r'''
query RequestQuestions($id: String!, $lobby: String!) {
  questions: RoomMessageList(beaconId: $id, threadItemId: $lobby) { id body authorId }
}
''',
        {'id': id, 'lobby': lobby},
      )),
  };
}

JsonObject _unwrapObject(JsonObject fields) => fields.map(
  (key, value) => MapEntry(key, _unwrapText(value)),
);

Object? _unwrapText(Object? value) => switch (value) {
  {'untrusted': true, 'text': final String text} => text,
  final JsonObject fields => _unwrapObject(fields),
  final List<Object?> items => items.map(_unwrapText).toList(),
  _ => value,
};
