import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const draftTool = 'tentura_post_draft';
const getTool = 'tentura_post_get';
const listTool = 'tentura_post_list';
const recipientsTool = 'tentura_post_recipients';
const publishTool = 'tentura_post_publish';
const postBody = 'Which books should we bring to the reading circle?';

/// The confirmation harness's default OAuth subject is not a valid app user
/// ID. Give each test a fresh author who can use both MCP and app GraphQL.
Future<void> registerPostTests(
  String name,
  void Function(RequestPgFixture Function()) tests,
) => ConfirmationPgFixture.register(
  name,
  (fixture) {
    late RequestPgFixture data;
    setUp(() async {
      final privacy = fixture();
      final people = PeopleReadPgFixture(
        McpPgFixture(privacy.oauth, requestContext: const {}),
      );
      final owner = await people.createUser('Post author');
      final token = await people.token(owner, scopes: requestScopes);
      final lookup = await privacy.oauth.lookupAccess(token);
      final grant = (id: lookup!.grant.consent.id, token: token);
      await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
      data = RequestPgFixture(privacy, grant, owner);
    });
    tests(() => data);
  },
  grouped: true,
  contactMatchHmacKeys: '1:request-privacy-test-key',
);

Future<String> postReadToken(RequestPgFixture data, String viewer) async {
  // The OAuth fixture uses a single state value across independent consents.
  await data.mcp.oauth.query('DELETE FROM public.oauth_authorize_tx');
  return readToken(data, viewer);
}

JsonObject applied(http.Response response) =>
    requireJsonMap(expectApplied(response)['structuredContent']);

JsonObject denied(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final refusal = toolErrorDetails(result);
  expect(refusal['code'], isA<String>().having((s) => s, 'reason', isNotEmpty));
  return refusal;
}

/// Start outside the tool under test so a broken draft writer cannot mask
/// failures in reads or delivery. Use the same defaults as the app composer.
Future<String> seedPost(RequestPgFixture data, {String? author}) async {
  final id = generateId('B');
  await data.mcp.oauth.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable)
VALUES (@id, @author, '', @body, 1, 3, 1, false)
''',
    {'id': id, 'author': author ?? data.owner, 'body': postBody},
  );
  return id;
}

Future<String> peer(RequestPgFixture data, String name) async {
  final people = PeopleReadPgFixture(data.mcp);
  final user = await people.createUser(name);
  await people.voteFor(data.owner, user);
  await people.voteFor(user, data.owner);
  return user;
}

Future<void> block(RequestPgFixture data, String user) => data.mcp.oauth.query(
  '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@user, @owner, @user)
''',
  {'user': user, 'owner': data.owner},
);

Future<Object?> app(
  RequestPgFixture data,
  String viewer,
  String document,
  String field,
) => data.mcp.graphqlSuccess(
  getIt<AuthCase>().issueAccessToken(viewer).rawToken,
  document,
  field,
);

Future<JsonObject?> summary(
  RequestPgFixture data,
  String viewer,
  String id,
) async =>
    await app(data, viewer, '''
query { postSummary(id: "$id") {
  id authorId authorName authorAvatar forwardedById forwardedByName
  rootImageUrl rootImageUrls rootImageCount rootExcerpt expiresAt status
} }
''', 'postSummary')
        as JsonObject?;

/// Compare the same viewer's app and agent projections, including explicit
/// nulls (no relay, image or expiry) rather than treating absent fields as null.
Future<({JsonObject gql, JsonObject post})> expectSummaryParity(
  RequestPgFixture data,
  String viewer,
  String id,
) async {
  final gql = await summary(data, viewer, id);
  expect(gql, containsPair('id', id));
  final post = readToolOutput(
    await readTool(data, await postReadToken(data, viewer), getTool, {
      'post_id': id,
    }),
  );
  expect(post['post_id'] ?? post['id'], gql!['id']);
  for (final key in [
    'authorId',
    'authorName',
    'authorAvatar',
    'forwardedById',
    'forwardedByName',
    'rootImageUrl',
    'rootImageUrls',
    'rootImageCount',
    'expiresAt',
  ]) {
    expect(post, contains(key));
    expect(readTextOf(post[key]), gql[key], reason: '$viewer / $key');
  }
  return (gql: gql, post: post);
}

Future<List<Object?>> myPosts(RequestPgFixture data, String viewer) async => [
  for (final item in jsonRows(
    await app(data, viewer, 'query { myPosts { id } }', 'myPosts'),
  ))
    item['id'],
];

Future<JsonObject> appPublish(
  RequestPgFixture data,
  String id, [
  List<String> recipients = const [],
]) async => requireJsonMap(
  await app(data, data.owner, '''
mutation { postPublish(id: "$id", body: ${jsonEncode(postBody)},
  recipientIds: ${jsonEncode(recipients)}) { beaconId rootMessageId expiresAt } }
''', 'postPublish'),
);

Future<JsonObject> postRow(RequestPgFixture data, String id) async =>
    (await data.mcp.oauth.query(
      '''
SELECT id, user_id, description, kind, status, forward_policy, post_lifetime_hours,
       post_root_message_id, published_at, expires_at, is_discoverable, xmin::text
FROM public.beacon WHERE id = @id
''',
      {'id': id},
    )).single.toColumnMap();

Future<JsonObject> effects(RequestPgFixture data, String id) async =>
    (await data.mcp.oauth.query(
      '''
SELECT
  (SELECT count(*) FROM public.beacon_forward_edge WHERE beacon_id = @id) AS edges,
  (SELECT count(*) FROM public.notification_outbox WHERE beacon_id = @id) AS notifications,
  (SELECT count(*) FROM public.beacon_room_message WHERE beacon_id = @id) AS messages,
  (SELECT count(*) FROM public.phantom_pending_forward WHERE beacon_id = @id) AS pending,
  (SELECT count(*) FROM public.invitation WHERE user_id = @owner) AS invitations
''',
      {'id': id, 'owner': data.owner},
    )).single.toColumnMap();

Future<void> expectPrivateDraft(RequestPgFixture data, String id) async {
  final row = await postRow(data, id);
  expect(row['user_id'], data.owner);
  expect(row['kind'], BeaconKind.post.value);
  expect(row['status'], BeaconStatus.draft.smallintValue);
  expect(row['is_discoverable'], isFalse);
  expect(row['published_at'], isNull);
  expect(row['post_root_message_id'], isNull);
  expect(await effects(data, id), {
    'edges': 0,
    'notifications': 0,
    'messages': 0,
    'pending': 0,
    'invitations': 0,
  });
}

/// Check both the text and machine response; in particular a summary count
/// must not leak on one channel while the other returns a generic error.
Future<void> expectMissing(
  RequestPgFixture data,
  String token,
  String tool,
  String id,
) async {
  Future<Object?> refusal(String target) async {
    final response = await readTool(data, token, tool, {'post_id': target});
    refusalOf(response); // rejects an unregistered tool
    final envelope = requireJsonMap(jsonDecode(response.body));
    final error = envelope['error'];
    if (error != null) return error;
    denied(response);
    return requireResult(response);
  }

  expect(await refusal(id), await refusal(generateId('B')));
}

Future<void> expectHidden(
  RequestPgFixture data,
  String user,
  String id, {
  List<String> visibleIds = const [],
}) async {
  expect(await summary(data, user, id), isNull);
  final appIds = await myPosts(data, user);
  expect(appIds, isNot(contains(id)));
  expect(appIds, unorderedEquals(visibleIds));
  final token = await postReadToken(data, user);
  await expectMissing(data, token, getTool, id);
  final output = readToolOutput(await readTool(data, token, listTool, {}));
  final listed = jsonRows(output['items']).map((item) => item['post_id']);
  expect(listed, isNot(contains(id)));
  expect(listed, unorderedEquals(visibleIds));
  expect(output['nextCursor'], isNull);
}
