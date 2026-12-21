import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

/// The read tool that returns the General room's peer read watermarks.
const discussionWatermarks = 'tentura_discussion_watermarks';

/// One explicit mention as the MCP write takes it: the user and the
/// `@<name>` span it covers in the body.
typedef McpMention = ({String userId, int offset, int length});

/// Conversation actions over HTTP MCP, beside the app's own path for the
/// same viewer.
extension ConversationActions on DiscussionPgFixture {
  BeaconRoomCase get app => getIt<BeaconRoomCase>();

  PeopleReadPgFixture get people => PeopleReadPgFixture(mcp);

  /// `tentura_discussion_post` with the optional reply target and explicit
  /// mentions.
  Future<http.Response> write(
    String operation,
    String body, {
    String scope = 'discussion',
    String? requestId,
    String? messageId,
    String? replyTo,
    List<McpMention>? mentions,
  }) => data.call(discussionPost, operation, {
    'request_id': requestId ?? request,
    'scope': scope,
    'body': body,
    'message_id': ?messageId,
    'reply_to_message_id': ?replyTo,
    if (mentions != null)
      'mentions': [
        for (final m in mentions)
          {'user_id': m.userId, 'offset': m.offset, 'length': m.length},
      ],
  });

  Future<http.Response> readResponse({
    String scope = 'discussion',
    String? messageId,
  }) => callPeopleReadTool(mcp, data.grant.token, 'tentura_discussion_read', {
    'request_id': request,
    'scope': scope,
    'message_id': ?messageId,
  });

  /// The caller's tentura_discussion_read items.
  Future<List<JsonObject>> readItems({String scope = 'discussion'}) async =>
      jsonRows(readToolOutput(await readResponse(scope: scope))['items']);

  /// The app's RoomMessageList projection for [viewer].
  Future<List<Map<String, Object?>>> appMessages(
    String viewer, {
    String? thread,
  }) => app.listMessages(
    beaconId: request,
    userId: viewer,
    threadItemId: thread,
  );

  Future<http.Response> watermarks({String? requestId}) => callPeopleReadTool(
    mcp,
    data.grant.token,
    discussionWatermarks,
    {'request_id': requestId ?? request},
  );

  Future<http.Response> nowLine(
    String operation,
    String text,
    int baseRevision, {
    String? requestId,
  }) => data.call('tentura_discussion_act', operation, {
    'request_id': requestId ?? request,
    'action': 'now_line',
    'text': text,
    'base_revision': baseRevision,
  });

  Future<http.Response> semanticDone(
    String operation,
    String messageId, {
    String? requestId,
  }) => data.call('tentura_discussion_act', operation, {
    'request_id': requestId ?? request,
    'action': 'semantic_done',
    'message_id': messageId,
  });

  Future<http.Response> react(String operation, String messageId) =>
      act('react', operation, {'message_id': messageId, 'emoji': '👍'});

  /// Opens the Request's Questions lobby (or finds the open one); returns
  /// its id.
  Future<String> openQuestions({String? requestId}) async {
    final open = await mcp.oauth.query(
      'SELECT id FROM public.coordination_item WHERE beacon_id = @id AND kind = 7',
      {'id': requestId ?? request},
    );
    if (open.isNotEmpty) return open.first.single! as String;
    final lobby = generateId('C');
    await mcp.oauth.query(
      '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published, published_at, source, ordering)
VALUES (@lobby, @id, 7, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
      {'lobby': lobby, 'id': requestId ?? request, 'author': organizer},
    );
    return lobby;
  }

  /// A Questions message the organizer wrote through the app.
  Future<String> organizerQuestion(String lobby, String body) async =>
      (await app.createMessage(
            beaconId: request,
            userId: organizer,
            body: body,
            threadItemId: lobby,
          ))['id']!
          as String;

  /// A second Request by the organizer with one organizer message in its
  /// Discussion; the caller is admitted there only when [callerAdmitted].
  Future<({String request, String message})> otherRequest({
    required bool callerAdmitted,
  }) async {
    final other = await people.createRequest(organizer, 'Paint the hall');
    if (callerAdmitted) await admitIn(other, caller);
    final message = await app.createMessage(
      beaconId: other,
      userId: organizer,
      body: 'Brushes are in the shed.',
    );
    return (request: other, message: message['id']! as String);
  }

  /// An organizer question in this Request's Questions, which the organizer
  /// then removes the caller from: the caller stays in the Discussion but can
  /// no longer see the question.
  Future<String> questionHiddenFromCaller() async {
    final question = await organizerQuestion(
      await openQuestions(),
      'Who has the spare key?',
    );
    await mcp.oauth.query(
      '''
INSERT INTO public.beacon_lobby_ban (beacon_id, user_id, banned_by)
VALUES (@id, @user, @author)
''',
      {'id': request, 'user': caller, 'author': organizer},
    );
    return question;
  }

  /// The caller's unread counts for this Request, as Request cards show them.
  Future<({int discussion, int questions})> unread(String userId) async {
    final summary = (await getIt<BeaconRoomRepositoryPort>()
        .unreadRoomSummaries([request], viewerUserId: userId))[request]!;
    return (discussion: summary.discussion, questions: summary.questions);
  }

  Future<void> admitIn(String requestId, String userId) => mcp.oauth.query(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @user, @role, @access)
''',
    {
      'id': requestId,
      'user': userId,
      'role': BeaconParticipantRoleBits.helper,
      'access': RoomAccessBits.admitted,
    },
  );

  /// Counts of the rows a conversation write can leave behind, over every
  /// Request, so a refused write is seen to change nothing anywhere.
  Future<Map<String, int>> writeCounts() async {
    final row = (await mcp.oauth.query('''
SELECT
  (SELECT count(*) FROM public.beacon_room_message)::int,
  (SELECT count(*) FROM public.beacon_room_message_reaction)::int,
  (SELECT count(*) FROM public.beacon_room_message
     WHERE semantic_marker IS NOT NULL)::int,
  (SELECT count(*) FROM public.beacon_activity_event)::int
''')).single;
    return {
      'messages': row[0]! as int,
      'reactions': row[1]! as int,
      'markers': row[2]! as int,
      'activity_events': row[3]! as int,
    };
  }

  /// Every beacon_room_seen row of [userId], as JSON text.
  Future<List<String>> seenRows(String userId) async {
    final rows = await mcp.oauth.query(
      '''
SELECT to_jsonb(r)::text FROM public.beacon_room_seen r
WHERE user_id = @user ORDER BY 1
''',
      {'user': userId},
    );
    return [for (final row in rows) row.single! as String];
  }
}

JsonObject messageItem(List<Map<String, Object?>> rows, String id) =>
    rows.singleWhere((row) => row['id'] == id);

/// The app's mention spans for a RoomMessageList row.
Object? appMentionSpans(Map<String, Object?> row) =>
    jsonDecode(row['mentionSpansJson']! as String);

/// A refused read: a JSON-RPC error or a tool error, never data.
void expectReadRefused(http.Response response) {
  final decoded = jsonDecode(response.body) as JsonObject;
  if (decoded.containsKey('error')) return;
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
}

/// A refused write: either a JSON-RPC error, or a tool result with
/// `isError: true`. A success result fails the test.
void expectWriteRefused(http.Response response) {
  final decoded = jsonDecode(response.body) as JsonObject;
  if (decoded['error'] case final JsonObject error) {
    expect(error['code'], isA<int>(), reason: response.body);
    return;
  }
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
}

/// The whole refusal of a write: the JSON-RPC error, or the tool error's
/// structured content and text. Occurrences of [target] (the id the caller
/// sent itself) are masked, so refusals for different targets compare equal
/// exactly when they tell the caller the same thing.
String refusalOf(http.Response response, {String? target}) {
  final decoded = jsonDecode(response.body) as JsonObject;
  final Object? refusal;
  if (decoded['error'] case final JsonObject error) {
    refusal = {'rpc': error['code'], 'message': error['message']};
  } else {
    final result = requireResult(response);
    expect(result['isError'], isTrue, reason: response.body);
    refusal = {
      'structured': result['structuredContent'],
      'text': [
        for (final part in (result['content'] as List?) ?? const [])
          if (part is Map && part['text'] is String) part['text'],
      ],
    };
  }
  final text = jsonEncode(refusal);
  expect(
    text,
    isNot(
      anyOf('{"structured":null,"text":[]}', '{"rpc":null,"message":null}'),
    ),
    reason: 'a refusal must say something: ${response.body}',
  );
  return target == null ? text : text.replaceAll(target, '<target>');
}
