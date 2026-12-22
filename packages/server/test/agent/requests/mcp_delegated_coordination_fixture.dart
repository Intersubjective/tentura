import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_participants_fixture.dart' show field;
import 'mcp_request_pg_fixture.dart';

enum DelegatedAction {
  create('AuthorInviteCreate', 'author_invite_create', 'admission.write'),
  accept('AuthorInviteAccept', 'author_invite_accept', 'requests.write'),
  decline('AuthorInviteDecline', 'author_invite_decline', 'requests.write'),
  revert(
    'AuthorInviteRevertDecline',
    'author_invite_revert_decline',
    'requests.write',
  ),
  withdraw('AuthorInviteWithdraw', 'author_invite_withdraw', 'requests.write'),
  promote('BeaconStewardPromote', 'steward_promote', 'admission.write'),
  ban('BeaconLobbyBan', 'questions_ban', 'requests.write'),
  unban('BeaconLobbyUnban', 'questions_unban', 'requests.write'),
  mine('MyPendingAuthorInvites', 'my_author_invites', readScope),
  invites('BeaconAuthorInvites', 'request_author_invites', readScope),
  team('BeaconTeamAcquaintances', 'team_acquaintances', readScope),
  access('BeaconLobbyAccess', 'questions_access', readScope);

  const DelegatedAction(this.operation, String name, this.scope)
    : tool = 'tentura_$name';
  final String operation;
  final String tool;
  final String scope;
  bool get destructive => this == decline || this == withdraw || this == ban;
  bool get byInvitee => this == accept || this == decline || this == revert;
}

const inviteNote = 'Bring the moving straps';
const childTitle = 'Move the piano';

extension DelegatedCaller on KnowledgeViewer {
  Future<void> policy({
    AgentAdmissionMode admission = AgentAdmissionMode.any,
    AgentConfirmMode confirm = AgentConfirmMode.negativeOnly,
    List<String> scopes = authorizeScopes,
  }) async => mcp.expectMutationSuccess(
    jwt,
    updateGrant(
      grant,
      scopes,
      version: await mcp.grantVersion(jwt, grant),
      admissionMode: admission,
      confirmMode: confirm,
    ),
    'agentGrantUpdate',
  );

  Future<http.Response> attempt(
    DelegatedAction action,
    JsonObject args, {
    String? operation,
    bool confirm = false,
  }) async {
    final response = await call(action.tool, {
      ...args,
      'operation_id': operation ?? generateId('op'),
      if (confirm) 'confirm': true,
    });
    // Valid calls must return tool results, including previews and refusals.
    // A revoked or insufficient grant may instead fail at HTTP auth.
    if (response.statusCode == 200) requireResult(response);
    return response;
  }

  // Use the returned operation key, never bypass a requested preview. Some
  // state refusals are only available once a destructive call is confirmed.
  Future<http.Response> decide(DelegatedAction action, JsonObject args) async {
    final response = await attempt(action, args);
    if (jsonDecode(response.body) case {
      'result': {'structuredContent': {'code': 'confirmation_required'}},
    }) {
      return attempt(
        action,
        args,
        operation: expectConfirmationRequired(response),
        confirm: true,
      );
    }
    return response;
  }

  Future<JsonObject> apply(DelegatedAction action, JsonObject args) async =>
      expectApplied(await decide(action, args))['structuredContent']!
          as JsonObject;
}

/// The same author and earlier Post member can exercise two independent
/// Requests (one through the app and one through MCP) without sharing invites.
final class DelegatedRequest {
  DelegatedRequest._(this.author, this.member, this.post, this.host, this.id);
  final KnowledgeViewer author;
  final KnowledgeViewer member;
  final String post;
  final String host;
  final String id;
  McpPgFixture get api => author.mcp;
  PeopleReadPgFixture get people => PeopleReadPgFixture(api);
  JsonObject get request => {'request_id': id};
  JsonObject target(String user) => {...request, 'user_id': user};
  JsonObject get invitation => {...target(member.id), 'note': inviteNote};

  static Future<KnowledgeViewer> actor(McpPgFixture api, String user) async {
    final viewer = await KnowledgeViewer.create(
      api,
      user,
      scopes: authorizeScopes,
    );
    await viewer.policy();
    return viewer;
  }

  static Future<DelegatedRequest> seed(McpPgFixture api) async {
    final people = PeopleReadPgFixture(api);
    return bud(
      await actor(api, await people.createUser('Organizer')),
      await actor(api, await people.createUser('Mover')),
    );
  }

  static Future<DelegatedRequest> bud(
    KnowledgeViewer author,
    KnowledgeViewer member,
  ) async {
    final api = author.mcp;
    final post = generateId('B');
    final id = generateId('B');
    final host = await PeopleReadPgFixture(api).createUser('Post host');
    // A warm first responder is eligible without any vote or manual link.
    final message = generateId('R');
    await api.oauth.query(
      '''
INSERT INTO public.beacon (id,user_id,title,description,status,kind,forward_policy,is_discoverable,published_at)
VALUES (@post,@host,'','',0,1,1,false,now())''',
      {'post': post, 'host': host},
    );
    await api.oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id,user_id,role,room_access)
VALUES (@post,@author,6,3), (@post,@member,6,3)''',
      {'post': post, 'author': author.id, 'member': member.id},
    );
    final response = {'message': message, 'post': post, 'member': member.id};
    await api.oauth.query(
      '''
INSERT INTO public.beacon_room_message (id,beacon_id,author_id,body)
VALUES (@message,@post,@member,'I have a van')''',
      response,
    );
    await api.oauth.query(
      '''
INSERT INTO public.post_first_response (beacon_id,user_id,source_kind,source_id)
VALUES (@post,@member,1,@message)''',
      response,
    );
    await api.oauth.query(
      '''
INSERT INTO public.beacon (id,user_id,title,description,status,parent_beacon_id,is_discoverable,published_at)
VALUES (@id,@author,@title,'Saturday',0,@post,false,now())''',
      {'id': id, 'author': author.id, 'title': childTitle, 'post': post},
    );
    return DelegatedRequest._(author, member, post, host, id);
  }

  Future<KnowledgeViewer> viewer(String user) => actor(api, user);
  Future<void> forward(String user) => api.oauth.query(
    'INSERT INTO public.beacon_forward_edge (beacon_id,sender_id,recipient_id) VALUES (@id,@author,@user)',
    {'id': id, 'author': author.id, 'user': user},
  );

  Future<void> volunteer(String user, {bool admit = false}) async {
    await forward(user);
    await getIt<HelpOfferCase>().offerHelp(
      beaconId: id,
      userId: user,
      message: 'I can help',
    );
    if (admit) {
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: id,
        offerUserId: user,
        actorUserId: author.id,
      );
    }
  }

  Future<void> block(String blocker, String blocked) => api.oauth.query(
    'INSERT INTO public.user_block (blocker_id,blocked_id,origin_id) VALUES (@a,@b,@a)',
    {'a': blocker, 'b': blocked},
  );

  Future<JsonObject> appInviteAction(
    DelegatedAction action, {
    String? invite,
    String? recipient,
  }) async {
    final actor = action.byInvitee ? member : author;
    final field = 'beacon${action.operation}';
    final create = action == DelegatedAction.create;
    final args = create
        ? 'beaconId: "$id", userId: "${recipient ?? member.id}", note: "$inviteNote"'
        : 'inviteId: "$invite"';
    final fields = create ? 'outcome inviteId' : 'status inviteId beaconId';
    final result = await api.graphqlSuccess(
      actor.jwt,
      'mutation { $field($args) { $fields } }',
      field,
    );
    return result! as JsonObject;
  }

  Future<String> invite() async {
    final result = await appInviteAction(DelegatedAction.create);
    expect(result['outcome'], 'invited');
    return result['inviteId']! as String;
  }

  Future<void> appManage(
    DelegatedAction action,
    String user,
  ) => api.expectMutationSuccess(
    author.jwt,
    'mutation { ${action.operation}(beaconId: "$id", ${action == DelegatedAction.promote ? 'stewardUserId' : 'userId'}: "$user") }',
    action.operation,
  );

  Future<List<JsonObject>> appInvites([
    KnowledgeViewer? reader,
  ]) async => jsonRows(
    await (reader ?? author).graph(
      'beaconAuthorInvites',
      'beaconAuthorInvites(beaconId: "$id") { inviteId inviteeId status note createdAt }',
    ),
  );

  Future<List<JsonObject>> pending([KnowledgeViewer? reader]) async => jsonRows(
    await (reader ?? member).graph(
      'myPendingAuthorInvites',
      'myPendingAuthorInvites { inviteId beaconId beaconTitle inviterId sourcePostId note createdAt }',
    ),
  );

  Future<List<JsonObject>> rows(String table) async => [
    for (final row in await api.oauth.query(
      'SELECT * FROM public.$table WHERE beacon_id = @id ORDER BY to_jsonb($table)::text',
      {'id': id},
    ))
      row.toColumnMap(),
  ];

  Future<JsonObject> effects() async => {
    for (final table in const [
      'beacon_author_invite',
      'beacon_forward_edge',
      'beacon_participant',
      'beacon_steward',
      'beacon_lobby_ban',
      'beacon_help_offer',
      'beacon_commitment_event',
      'beacon_activity_event',
      'beacon_room_message',
    ])
      table: await rows(table),
    'notifications': await author.rows('notification_outbox'),
    'attention': await author.rows('attention_occurrence'),
    'recipients': await author.rows('attention_occurrence_recipient'),
    'delivery': await author.rows('attention_channel_delivery'),
    'inbox': await author.rows('inbox_item'),
  };

  Future<void> expectHidden(DelegatedAction action) async {
    final outsider = await viewer(await people.createUser('Outside'));
    final hidden = await outsider.call(action.tool, request);
    final missing = await outsider.call(action.tool, {
      'request_id': generateId('B'),
    });
    expectMcpRefusal(hidden, 'request_unavailable');
    expect(hidden.bodyBytes, missing.bodyBytes);
    for (final secret in [id, author.id, member.id, inviteNote, childTitle]) {
      expect(hidden.body, isNot(contains(secret)));
    }
  }

  Future<void> expectNotAuthor(
    KnowledgeViewer caller,
    DelegatedAction action,
    String user,
  ) async {
    final before = await effects();
    final actual = await caller.attempt(action, target(user));
    expectMcpRefusal(actual, 'request_unavailable');
    final missing = await caller.attempt(action, {
      ...target(user),
      'request_id': generateId('B'),
    });
    expect(actual.bodyBytes, missing.bodyBytes);
    expect(await effects(), before);
  }
}

Future<void> expectStanding(
  DelegatedRequest r,
  int level,
  String? reason,
) async {
  final viewer = r.member;
  final policy = await r.api.oauth.query(
    'SELECT access FROM public.questions_access_levels(@id, ARRAY[@user]::text[])',
    {'id': r.id, 'user': viewer.id},
  );
  expect(policy.single.single, level);
  final app =
      (await viewer.graph(
            'BeaconLobbyAccess',
            'BeaconLobbyAccess(beaconId: "${r.id}") { canRead canPost readOnlyReason isHelper takesOffers messageCount unreadCount }',
          ))!
          as JsonObject;
  expect(app['canRead'], level > 0);
  expect(app['canPost'], level == 2);
  expect(app['readOnlyReason'], reason);
  final mcp = await viewer.read(DelegatedAction.access.tool, r.request);
  for (final name in ['canRead', 'canPost', 'readOnlyReason']) {
    expect(field(mcp, name), app[name], reason: name);
  }
  // No moderation list or other principal's standing, even nested.
  for (final key in mcp.keys) {
    final name = key.replaceAllMapped(
      RegExp('_(.)'),
      (m) => m[1]!.toUpperCase(),
    );
    if (name == 'requestId' || name == 'beaconId') {
      expect(mcp[key], r.id);
    } else if (name == 'level' || name == 'accessLevel') {
      expect(mcp[key], level);
    } else {
      expect(app, containsPair(name, mcp[key]));
    }
  }
}
