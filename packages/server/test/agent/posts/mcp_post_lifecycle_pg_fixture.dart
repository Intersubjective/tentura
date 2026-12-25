import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';
import 'mcp_post_tools_fixture.dart';

// The Post lifecycle over HTTP MCP. Reads take `post_id`; every write takes
// `operation_id` and `post_id` and needs `requests.write`, like the composer.
final firstResponsesTool = PostAction.firstResponses.tool;
final leaveTool = PostAction.leave.tool;
final returnTool = PostAction.returnTo.tool;
final muteTool = PostAction.mute.tool;
final unmuteTool = PostAction.unmute.tool;
final shortenTool = PostAction.shorten.tool;
final closeTool = PostAction.close.tool;
final stateTool = PostAction.state.tool;
final participationTool = PostAction.participation.tool;
const chatTool = 'tentura_discussion_read';

// Accept a qualified or unqualified domain code, not an arbitrary failure
// containing a fragment like "exten".
Matcher lifetimeCode(String meaning) => matches(
  RegExp(
    '^(?:post_)?(?:$meaning)\$',
    caseSensitive: false,
  ),
);
final notOpenCode = lifetimeCode(
  'not_open|already_closed|closed|expired|closed_or_expired',
);
final extensionCode = lifetimeCode(
  '(?:lifetime_)?(?:extend|extension)(?:_forbidden|_not_allowed|_denied)?|cannot_extend|would_extend',
);
final invalidLifetimeCode = lifetimeCode('invalid_lifetime');

enum Participation { author, addressee, left }

String _canonical(Object? value) =>
    value is String ? value.toLowerCase().replaceAll(RegExp('[ _-]'), '') : '';

/// The viewer may have a single role, or a role and a separate membership
/// state. A former recipient must never count as a current recipient.
Participation participationOf(JsonObject post) {
  final value =
      post['participation'] ??
      post['participationState'] ??
      post['participation_state'] ??
      post['myParticipation'] ??
      post['my_participation'];
  final fields = value is JsonObject ? value : post;
  final role =
      fields['role'] ??
      fields['participationRole'] ??
      fields['participation_role'] ??
      fields['viewerRole'] ??
      fields['viewer_role'] ??
      fields['myRole'] ??
      fields['my_role'];
  final state = value is JsonObject ? value['state'] ?? value['status'] : value;
  final labels = {_canonical(role), _canonical(state)};
  if (fields['hasLeft'] == true ||
      fields['has_left'] == true ||
      fields['left'] == true ||
      labels.any(
        {
          'left',
          'leftpost',
          'formeraddressee',
          'leftaddressee',
          'addresseeleft',
          'recipientleft',
          'withdrawn',
        }.contains,
      )) {
    return Participation.left;
  }
  if (fields['isAuthor'] == true ||
      fields['is_author'] == true ||
      labels.any({'author', 'owner', 'creator', 'postauthor'}.contains)) {
    return Participation.author;
  }
  if (fields['isAddressee'] == true ||
      fields['is_addressee'] == true ||
      labels.any(
        {
          'addressee',
          'recipient',
          'addressed',
          'activeaddressee',
          'currentaddressee',
          'activerecipient',
          'member',
        }.contains,
      )) {
    return Participation.addressee;
  }
  fail('No recognizable participation for the viewer: $post');
}

DateTime postExpiry(JsonObject post) {
  final value = post['expiresAt'] ?? post['expires_at'];
  expect(value, isA<String>(), reason: 'Missing Post expiry');
  return DateTime.parse(value! as String).toUtc();
}

Object? postKind(JsonObject post) =>
    post['kind'] ??
    post['beaconKind'] ??
    post['beacon_kind'] ??
    post['postKind'] ??
    post['post_kind'];
Object? postStatus(JsonObject post) =>
    post['status'] ??
    post['beaconStatus'] ??
    post['beacon_status'] ??
    post['postStatus'] ??
    post['post_status'];

/// A Post the app published to [recipients], so every lifecycle step starts
/// from the app's own delivery rather than from an MCP write under test.
Future<String> publishedPost(
  RequestPgFixture data, [
  List<String> recipients = const [],
]) async {
  final id = await seedPost(data);
  await appPublish(data, id, recipients);
  return id;
}

/// A write grant (requests.write) of [user], in the same confirmation mode as
/// the author's grant.
Future<ConfirmationGrant> writeGrant(RequestPgFixture data, String user) async {
  await data.mcp.oauth.query('DELETE FROM public.oauth_authorize_tx');
  final token = await PeopleReadPgFixture(
    data.mcp,
  ).token(user, scopes: requestScopes);
  final lookup = await data.mcp.oauth.lookupAccess(token);
  final grant = (id: lookup!.grant.consent.id, token: token);
  await data.privacy.setMode(grant, AgentConfirmMode.negativeOnly);
  return grant;
}

/// Run one lifecycle write as the grant `as` (the author's by default).
Future<http.Response> lifecycle(
  RequestPgFixture data,
  String tool,
  String id, {
  ConfirmationGrant? as,
  String? operation,
  JsonObject extra = const {},
}) => data.call(
  tool,
  operation ?? '$tool-${generateId('O')}',
  {'post_id': id, ...extra},
  asGrant: as,
);

/// The refusal of [response] (JSON-RPC error or tool error), after checking
/// that the tool exists.
Object? refusal(http.Response response) => refusalOf(response);

/// The same write by the same caller on an ID that never existed.
Future<Object?> unknownRefusal(
  RequestPgFixture data,
  String tool, {
  ConfirmationGrant? as,
  JsonObject extra = const {},
}) async =>
    refusal(await lifecycle(data, tool, generateId('B'), as: as, extra: extra));

/// Use the inventoried read for each capability. Existing callers still use
/// tentura_post_get, which is independently exercised with its legacy payload.
Future<http.Response> postGet(
  RequestPgFixture data,
  String viewer,
  String id, {
  String? tool,
}) async => readTool(
  data,
  await postReadToken(data, viewer),
  tool ?? stateTool,
  {'post_id': id},
);

/// Compare domain states, accepting the legacy numeric Post summary as well
/// as the enum name. Do not let fromSmallint's unknown-value fallback pass.
void expectPostStatus(JsonObject post, JsonObject row, String viewer) {
  final expected = BeaconStatus.fromSmallint(row['status']! as int);
  expect(
    postStatus(post),
    anyOf(equalsIgnoringCase(expected.name), expected.smallintValue),
    reason: viewer,
  );
}

/// The member's participant row and inbox status, without timestamps.
Future<JsonObject?> membership(
  RequestPgFixture data,
  String id,
  String user,
) async {
  final rows = await data.mcp.oauth.query(
    '''
SELECT bp.role, bp.room_access, bp.status,
       (SELECT array_agg(i.status ORDER BY i.status) FROM public.inbox_item i
        WHERE i.beacon_id = bp.beacon_id AND i.user_id = bp.user_id) AS inbox
FROM public.beacon_participant bp
WHERE bp.beacon_id = @id AND bp.user_id = @user
''',
    {'id': id, 'user': user},
  );
  return rows.isEmpty ? null : rows.single.toColumnMap();
}

/// Every participant row of the Post, timestamps included: a refused write
/// must leave all of it untouched.
Future<List<List<Object?>>> participants(
  RequestPgFixture data,
  String id,
) async => [
  for (final row in await data.mcp.oauth.query(
    '''
SELECT user_id, role, room_access, status, updated_at,
       (SELECT array_agg(i.status ORDER BY i.status) FROM public.inbox_item i
        WHERE i.beacon_id = bp.beacon_id AND i.user_id = bp.user_id)
FROM public.beacon_participant bp WHERE beacon_id = @id ORDER BY user_id
''',
    {'id': id},
  ))
    row.toList(),
];

/// The stored Post mute of [user], without its creation time.
Future<JsonObject?> muteRow(
  RequestPgFixture data,
  String id,
  String user,
) async {
  final rows = await data.mcp.oauth.query(
    '''
SELECT account_id, beacon_id, muted_until
FROM public.notification_beacon_mute
WHERE beacon_id = @id AND account_id = @user
''',
    {'id': id, 'user': user},
  );
  return rows.isEmpty ? null : rows.single.toColumnMap();
}

/// Run an app GraphQL operation as [user] and require it to succeed.
Future<void> appAction(
  RequestPgFixture data,
  String user,
  String document,
  String field,
) async => expect(await app(data, user, document, field), isTrue);

Future<void> appLeave(RequestPgFixture data, String user, String id) =>
    appAction(data, user, 'mutation { postLeave(id: "$id") }', 'postLeave');

Future<void> appReturn(RequestPgFixture data, String user, String id) =>
    appAction(data, user, 'mutation { postReturn(id: "$id") }', 'postReturn');

Future<void> appClose(RequestPgFixture data, String id) => appAction(
  data,
  data.owner,
  'mutation { postClose(id: "$id") }',
  'postClose',
);

Future<void> appMuteSet(
  RequestPgFixture data,
  String user,
  String id, {
  DateTime? until,
}) => appAction(
  data,
  user,
  'mutation { beaconMuteSet(beaconId: "$id"'
      '${until == null ? '' : ', mutedUntil: "${until.toUtc().toIso8601String()}"'}) }',
  'beaconMuteSet',
);

Future<void> appMuteClear(RequestPgFixture data, String user, String id) =>
    appAction(
      data,
      user,
      'mutation { beaconMuteClear(beaconId: "$id") }',
      'beaconMuteClear',
    );

/// Make the Post's end lie in the past, as time passing would.
Future<void> expire(RequestPgFixture data, String id) => data.mcp.oauth.query(
  '''
UPDATE public.beacon SET expires_at = now() - interval '1 minute'
WHERE id = @id
''',
  {'id': id},
);

// Each test gets a new RequestPgFixture and its own OAuth consents.
final _chatTokens = Expando<Map<String, String>>();

Future<String> chatToken(RequestPgFixture data, String user) async =>
    (_chatTokens[data] ??= {})[user] ??= await () async {
      await data.mcp.oauth.query('DELETE FROM public.oauth_authorize_tx');
      return PeopleReadPgFixture(
        data.mcp,
      ).token(user, scopes: ['discussions.read']);
    }();

/// The outcome of tentura_discussion_read on the Post Chat for [user]:
/// `{'ids': ...}` when allowed in, `{'refused': ...}` otherwise.
Future<JsonObject> mcpChat(
  RequestPgFixture data,
  String user,
  String id,
) async {
  final response = await callPeopleReadTool(
    data.mcp,
    await chatToken(data, user),
    chatTool,
    {'request_id': id, 'scope': 'discussion'},
  );
  final envelope = requireJsonMap(jsonDecode(response.body));
  if (envelope['error'] case final Object error) {
    refusalOf(response);
    return {'refused': error};
  }
  final result = requireResult(response);
  if (result['isError'] == true) {
    return {'refused': toolErrorDetails(result)};
  }
  final items = jsonRows(requireJsonMap(result['structuredContent'])['items']);
  return {
    'ids': [for (final item in items) item['id']]..sort(_byText),
  };
}

/// The app's own read of the same Post Chat for [user] (null: no access).
Future<List<Object?>?> appChat(String user, String id) async {
  final rows = await getIt<BeaconRoomCase>().readDiscussion(
    beaconId: id,
    userId: user,
    scope: RoomHistoryScope.discussion,
  );
  return rows == null
      ? null
      : ([for (final row in rows) row['id']]..sort(_byText));
}

int _byText(Object? a, Object? b) => '$a'.compareTo('$b');

/// [user]'s MCP Post Chat outcome equals the app's for the same user: the
/// same message IDs, or the refusal an unknown target gets.
Future<bool> expectChatMatchesApp(
  RequestPgFixture data,
  String user,
  String id, {
  String? label,
}) async {
  final expected = await appChat(user, id);
  final actual = await mcpChat(data, user, id);
  if (expected == null) {
    expect(actual, contains('refused'));
    expect(
      actual,
      await mcpChat(data, user, generateId('B')),
      reason: '${label ?? user}: refused like an unknown Post Chat',
    );
    return false;
  }
  expect(actual, {'ids': expected}, reason: '${label ?? user}: app messages');
  return true;
}
