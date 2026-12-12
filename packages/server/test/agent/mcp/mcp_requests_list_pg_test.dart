@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() => McpPgFixture.register('requests_list', (fixture) {
  group('Request lists', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String otherAuthor;
    late String token;

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewer = await data.createUser('Garden volunteer');
      otherAuthor = await data.createUser('Neighbourhood organizer');
      token = await data.token(viewer);
    });

    Future<http.Response> call([JsonObject args = const {}]) =>
        callPeopleReadTool(harness, token, 'tentura_requests_list', args);

    Future<List<JsonObject>> list() async =>
        jsonRows(readToolOutput(await call())['items']);

    Future<void> admit(String id) => harness.oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @viewer, @role, @access)
''',
      {
        'id': id,
        'viewer': viewer,
        'role': BeaconParticipantRoleBits.helper,
        'access': RoomAccessBits.admitted,
      },
    );

    Future<void> forward(String id) => harness.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @viewer)
''',
      {'id': id, 'author': otherAuthor, 'viewer': viewer},
    );

    test(
      'lists my published Request with its title and author relation',
      () async {
        const title = 'Plant new trees';
        final id = await data.createRequest(viewer, title);

        expect(await list(), [_item(id, title, 'author')]);
      },
    );

    test('lists a Request I joined with the helper relation', () async {
      const title = 'Repair community benches';
      final id = await data.createRequest(otherAuthor, title);
      await admit(id);

      expect(await list(), [_item(id, title, 'helper')]);
    });

    test('lists a Request sent to me with the forwarded relation', () async {
      const title = 'Deliver library books';
      final id = await data.createRequest(otherAuthor, title);
      await forward(id);

      expect(await list(), [_item(id, title, 'forwarded')]);
    });

    test('omits a Request I have no relationship to', () async {
      const title = 'Water the school garden';
      final own = await data.createRequest(viewer, title);
      await data.createRequest(otherAuthor, 'Sort donations');

      expect(await list(), [_item(own, title, 'author')]);
    });

    test('lists a forwarded Request I joined once, as a helper', () async {
      const title = 'Repair the garden gate';
      final id = await data.createRequest(otherAuthor, title);
      await forward(id);
      await admit(id);

      expect(await list(), [_item(id, title, 'helper')]);
    });

    test('lists my Request once as author when I am also a helper', () async {
      const title = 'Build a garden shed';
      final id = await data.createRequest(viewer, title);
      await admit(id);

      expect(await list(), [_item(id, title, 'author')]);
    });

    test('returns a cursor until both Requests have been listed', () async {
      final own = await data.createRequest(viewer, 'Plant new trees');
      final sent = await data.createRequest(
        otherAuthor,
        'Deliver library books',
      );
      await forward(sent);

      final first = readToolOutput(await call({'limit': 1}));
      final firstRows = jsonRows(first['items']);
      expect(firstRows, hasLength(1));
      expect(first['nextCursor'], allOf(isA<String>(), isNotEmpty));

      final last = readToolOutput(
        await call({'limit': 1, 'cursor': first['nextCursor']}),
      );
      final lastRows = jsonRows(last['items']);
      expect(lastRows, hasLength(1));
      expect(last['nextCursor'], isNull);
      expect(
        [firstRows.single['id'], lastRows.single['id']],
        unorderedEquals([own, sent]),
      );
    });

    test('rejects a page limit of 101 as invalid params', () async {
      final response = await call({'limit': 101});

      expectMcpError(response, -32602);
      expect(
        (jsonDecode(response.body) as JsonObject)['error'],
        containsPair('message', 'Invalid params'),
      );
    });
  });
});

Matcher _item(String id, String title, String relation) => allOf(
  containsPair('id', id),
  containsPair('title', readText(title)),
  containsPair('relation', relation),
);
