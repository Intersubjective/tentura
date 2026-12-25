import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';

const discussionPost = 'tentura_discussion_post';

final class DiscussionPgFixture {
  DiscussionPgFixture(this.data, this.organizer, this.request);

  final RequestPgFixture data;
  final String organizer;
  final String request;
  String get caller => data.owner;
  McpPgFixture get mcp => data.mcp;

  static Future<void> register(
    String name,
    void Function(DiscussionPgFixture Function()) tests, {
    bool admitted = true,
  }) => ConfirmationPgFixture.register(
    name,
    (fixture) {
      late DiscussionPgFixture room;
      setUp(() async {
        final harness = fixture();
        final grant = await harness.issue(
          scopes: ['discussions.read', 'discussions.write'],
        );
        final owner = await grantOwner(harness, grant);
        final data = RequestPgFixture(harness, grant, owner);
        final people = PeopleReadPgFixture(data.mcp);
        final author = await people.createUser('Anna Kim');
        final id = await people.createRequest(
          author,
          'Move the community desk',
        );
        room = DiscussionPgFixture(data, author, id);
        if (admitted) await room.admitCaller();
      });
      tests(() => room);
    },
    contactMatchHmacKeys: '1:discussion-privacy-test-key',
    // Each suite gets its own group, so a parity entrypoint can run several.
    grouped: true,
  );

  Future<void> admitCaller() => admitMember(caller);

  Future<void> admitMember(String userId) => mcp.oauth.query(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @user, @role, @access)
''',
    {
      'id': request,
      'user': userId,
      'role': BeaconParticipantRoleBits.helper,
      'access': RoomAccessBits.admitted,
    },
  );

  Future<String> humanMessage(String body, {bool other = false}) async {
    final message = await getIt<BeaconRoomCase>().createMessage(
      beaconId: request,
      userId: other ? organizer : caller,
      body: body,
    );
    return message['id']! as String;
  }

  Future<http.Response> post(
    String operation,
    String body, {
    String scope = 'discussion',
    String? messageId,
  }) => data.call(discussionPost, operation, {
    'request_id': request,
    'scope': scope,
    'body': body,
    'message_id': ?messageId,
  });

  Future<List<JsonObject>> messages() async {
    final rows = await mcp.oauth.query(
      'SELECT * FROM public.beacon_room_message WHERE beacon_id = @id ORDER BY id',
      {'id': request},
    );
    return [for (final row in rows) row.toColumnMap()];
  }

  Future<List<String>> readIds({String scope = 'discussion'}) async {
    final response = await callPeopleReadTool(
      mcp,
      data.grant.token,
      'tentura_discussion_read',
      {'request_id': request, 'scope': scope},
    );
    return [
      for (final item in jsonRows(readToolOutput(response)['items']))
        item['id']! as String,
    ];
  }
}

String postedId(http.Response response) {
  final result = expectApplied(response);
  final output = requireJsonMap(result['structuredContent']);
  expect(output['message_id'], allOf(isA<String>(), isNotEmpty));
  return output['message_id']! as String;
}

void expectWriteDenied(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(
    toolErrorDetails(result),
    isNot(containsPair('code', 'confirmation_required')),
  );
}
