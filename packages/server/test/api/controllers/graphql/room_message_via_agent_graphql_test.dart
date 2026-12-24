@Tags(['pg'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts.dart' show kContextJwtKey;
import 'package:tentura_server/domain/entity/jwt_entity.dart';

import '../../../agent/discussion/mcp_discussion_pg_fixture.dart';
import '../../../agent/mcp/mcp_confirmation_pg_fixture.dart'
    show requireJsonMap;
import '../../../agent/mcp/mcp_people_read_pg_fixture.dart'
    show JsonObject, jsonRows;

Future<void> main() => DiscussionPgFixture.register('room_via_agent', (
  fixture,
) {
  test(
    'RoomMessageList distinguishes assistant posts from RoomMessageCreate for the same author',
    () async {
      final room = fixture();
      final router = Router().plus
        ..post('/api/v2/graphql', getIt<GraphqlController>().handler);

      Future<JsonObject> graphql(String viewer, String query) async {
        final response = await router.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v2/graphql'),
            headers: {'content-type': 'application/json'},
            context: {kContextJwtKey: JwtEntity(sub: viewer)},
            body: jsonEncode({'query': query}),
          ),
        );
        final body = await response.readAsString();
        expect(response.statusCode, 200, reason: body);
        final payload = requireJsonMap(jsonDecode(body));
        expect(payload['errors'], isNull, reason: body);
        return requireJsonMap(payload['data']);
      }

      final created = await graphql(room.caller, '''
mutation {
  RoomMessageCreate(beaconId: "${room.request}", body: "I have the keys.") { id }
}
''');
      final human = requireJsonMap(created['RoomMessageCreate'])['id'];
      expect(human, isNotEmpty);
      final post = await room.post('arrival', 'Arriving at noon.');
      final listed = await graphql(room.organizer, '''
query {
  RoomMessageList(beaconId: "${room.request}") { id viaAgent }
}
''');
      final rows = jsonRows(listed['RoomMessageList']);
      expect(rows, contains(equals({'id': human, 'viaAgent': false})));
      expect(rows, contains(equals({'id': postedId(post), 'viaAgent': true})));
    },
  );
});
