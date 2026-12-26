import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../posts/mcp_post_pg_fixture.dart' show seedPost;
import '../token/oauth_token_pg_fixture.dart' show OAuthTokenFixture;
import 'mcp_request_pg_fixture.dart';

export '../../support/forward_preapproval_pg_fixture.dart';
export '../grants/agent_grants_pg_fixture.dart';
export '../mcp/mcp_people_read_pg_fixture.dart'
    show JsonObject, callPeopleReadTool, jsonRows, readText, readToolOutput;
export 'mcp_request_pg_fixture.dart';

const updateShare = 'tentura_share_update';
const pendingRead = 'tentura_request_pending_forwards';
const confirmOffer = 'tentura_offered_forward_confirm';
const dismissOffer = 'tentura_offered_forward_cancel';
const revokeApproval = 'tentura_share_preapproval_revoke';
const openForwarding = 'tentura_forwarding_open';
const routingRead = 'tentura_routing_mutes';
const setMute = 'tentura_routing_mute_set';
const markRead = 'tentura_forward_mark_read';
const controls = {
  updateShare: ['request_id', 'recipient_id'],
  confirmOffer: ['request_id', 'pending_id', 'merge_id'],
  dismissOffer: ['pending_id', 'merge_id'],
  revokeApproval: ['request_id', 'recipient_id'],
  openForwarding: ['post_id'],
  setMute: ['slug'],
  markRead: ['request_id'],
};
const controlReads = [pendingRead, routingRead];
const savedNote = 'Please bring the folding table';

Future<RequestPgFixture> controlGrant(
  McpPgFixture api, {
  String user = grantOwner,
  List<String> scopes = requestScopes,
  AgentConfirmMode mode = AgentConfirmMode.none,
}) async {
  // The OAuth harness reuses state across consents.
  await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
  final token = await PeopleReadPgFixture(api).token(user, scopes: scopes);
  final access = await api.oauth.lookupAccess(token);
  final grant = (id: access!.grant.consent.id, token: token);
  final privacy = ConfirmationPgFixture(api.oauth);
  await privacy.setMode(grant, mode);
  return RequestPgFixture(privacy, grant, user);
}

Future<JsonObject> discover(RequestPgFixture actor, String tool) async {
  final listed = listedMcpTools(
    await listMcpTools(actor.mcp.probe, actor.grant.token),
  );
  return listed.singleWhere(
    (t) => t['name'] == tool,
    orElse: () => fail('Missing $tool from production tools/list'),
  );
}

Future<http.Response> invokeControl(
  RequestPgFixture actor,
  String tool,
  JsonObject args,
) => controlReads.contains(tool)
    ? callPeopleReadTool(actor.mcp, actor.grant.token, tool, args)
    : actor.call(tool, generateId('O'), args);

void refused(http.Response response, {required Object code}) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final detail = toolErrorDetails(result);
  expect(detail['code'], code, reason: response.body);
}

// A slug can be refused at input validation or by the domain. Do not
// mistake an unknown tool (also -32602) for a validation success.
Future<void> invalidSlug(
  RequestPgFixture actor,
  String tool,
  JsonObject args,
) async {
  await discover(actor, tool);
  final reply = await invokeControl(actor, tool, args);
  if ((jsonDecode(reply.body) as JsonObject).containsKey('error')) {
    expectMcpError(reply, -32602);
  } else {
    refused(
      reply,
      code: isIn([
        'invalid_slug',
        'unknown_slug',
        'invalid_capability',
        'unknown_capability',
        if (tool == updateShare) ...[
          'invalid_reasons',
          'invalid_reason',
          'invalid_request',
        ],
      ]),
    );
  }
}

/// Snapshot business data, not OAuth timestamps or the audit/confirmation log.
/// Compare row fingerprints so assertion output cannot print personal links.
Future<Map<String, List<Object?>>> controlState(McpPgFixture api) async => {
  for (final table in [
    'beacon',
    'beacon_forward_edge',
    'phantom_pending_forward',
    'person_capability_event',
    'capability_routing_mute',
    'invitation',
    'notification_outbox',
    'attention_occurrence',
    'attention_occurrence_recipient',
    'attention_channel_delivery',
    'inbox_item',
    'beacon_activity_event',
    'beacon_help_offer',
    'beacon_participant',
    'agent_budget_usage',
  ])
    table: [
      for (final row in await api.oauth.query(
        'SELECT md5(to_jsonb(t)::text) FROM public.$table t ORDER BY 1',
      ))
        row.single,
    ],
};

Future<List<JsonObject>> edgesFor(ForwardShare share) async => [
  for (final row in await share.api.oauth.query(
    'SELECT * FROM public.beacon_forward_edge WHERE beacon_id = @id ORDER BY id',
    {'id': share.id},
  ))
    row.toColumnMap(),
];

Future<List<JsonObject>> appPending(ForwardShare share, {String? jwt}) async =>
    jsonRows(
      await share.api.graphqlSuccess(jwt ?? share.authorJwt, '''
  {
    beaconPendingForwards(beaconId: "${share.id}") {
      id phantomId displayName state mergeId isAccount
    }
  }''', 'beaconPendingForwards'),
    );

void expectPendingRows(List<JsonObject> rows, List<JsonObject> app) {
  expect(
    rows.map((row) => row['id']),
    unorderedEquals(app.map((row) => row['id'])),
  );
  for (final expected in app) {
    final row = rows.singleWhere((r) => r['id'] == expected['id']);
    for (final key in ['phantomId', 'state', 'mergeId', 'isAccount']) {
      expect(row, containsPair(key, expected[key]), reason: key);
    }
    expect(row['displayName'], readText(expected['displayName']! as String));
  }
}

Future<List<JsonObject>> pendingItems(
  RequestPgFixture actor,
  String request, {
  Iterable<String> privateValues = const [],
}) async {
  final reply = await invokeControl(actor, pendingRead, {
    'request_id': request,
  });
  final payload = readToolOutput(reply);
  for (final secret in ['/invite/', ...privateValues]) {
    expect(
      reply.body.contains(secret),
      isFalse,
      reason: 'Private data in pending read',
    );
  }
  final rows = jsonRows(payload['items'] ?? payload['pending']);
  return [
    for (final row in rows)
      {
        for (final entry in row.entries)
          entry.key.replaceAllMapped(
            RegExp('_([a-z])'),
            (m) => m[1]!.toUpperCase(),
          ): entry.value,
      },
  ];
}

/// Save the same personal Request link as the app and, optionally, complete
/// both sides of a manual link. A proposal alone is not a delivery offer.
final class SavedForward {
  SavedForward(this.share, this.phantom, this.id, this.code, this.owner);
  final String owner;
  final ForwardShare share;
  final String phantom;
  final String id;
  final String code;
  late String user;
  late String merge;

  static Future<SavedForward> save(
    ForwardShare share, {
    String owner = grantOwner,
  }) async {
    final people = getIt<PhantomCase>();
    final phantom = await people.create(
      ownerId: owner,
      name: 'Desk helper ${generateId('N')}',
    );
    final code = await people.forwardRequest(
      ownerId: owner,
      phantomId: phantom,
      beaconId: share.id,
      note: savedNote,
    );
    final rows = await share.api.oauth.query(
      '''
SELECT id, state FROM public.phantom_pending_forward
WHERE beacon_id = @request AND phantom_id = @phantom AND sender_id = @owner
''',
      {'request': share.id, 'phantom': phantom, 'owner': owner},
    );
    expect(rows.single[1], 'pending');
    return SavedForward(share, phantom, rows.single[0]! as String, code, owner);
  }

  Future<JsonObject> row() async => (await share.api.oauth.query(
    'SELECT * FROM public.phantom_pending_forward WHERE id = @id',
    {'id': id},
  )).single.toColumnMap();

  Future<void> link() async {
    final api = share.api;
    user = await share.recipient(sender: owner);
    await api.expectMutationSuccess(
      owner == grantOwner ? share.authorJwt : await api.humanJwt(user: owner),
      'mutation { phantomLink(phantomId: "$phantom", userId: "$user") }',
      'phantomLink',
    );
    final jwt = await api.humanJwt(user: user);
    final proposals = jsonRows(
      await api.graphqlSuccess(
        jwt,
        '{ phantomLinkProposals { id } }',
        'phantomLinkProposals',
      ),
    );
    await api.expectMutationSuccess(
      jwt,
      'mutation { phantomLinkProposalAnswer(id: "${proposals.single['id']}", confirm: true) }',
      'phantomLinkProposalAnswer',
    );
    final offered = await row();
    expect(offered['state'], 'offered');
    expect(offered['recipient_id'], user);
    merge = offered['merge_id']! as String;
  }

  JsonObject get dismissal => {'pending_id': id, 'merge_id': merge};
  JsonObject get confirmation => {'request_id': share.id, ...dismissal};
}

Future<String> controlPost(
  RequestPgFixture actor, {
  bool draft = false,
  bool open = false,
}) async {
  final id = await seedPost(actor);
  if (!open) {
    await actor.mcp.oauth.query(
      'UPDATE public.beacon SET forward_policy = 0 WHERE id = @id',
      {'id': id},
    );
  }
  if (!draft) {
    final result = await actor.mcp.graphqlSuccess(
      await actor.mcp.humanJwt(user: actor.owner),
      '''
mutation { postPublish(id: "$id", body: "Saturday plans", forwardPolicy: ${open ? 1 : 0},
  recipientIds: []) { beaconId } }
''',
      'postPublish',
    );
    expect(result, containsPair('beaconId', id));
  }
  return id;
}

/// Valid arguments for each surface, so permission and replay cases exercise
/// a real operation rather than failing for a missing object.
Future<JsonObject> controlTarget(RequestPgFixture actor, String tool) async {
  if (tool == routingRead) return {};
  if (tool == setMute) return {'slug': 'transport', 'muted': true};
  if (tool == openForwarding) return {'post_id': await controlPost(actor)};
  final share = await ForwardShare.create(actor.mcp);
  final args = {'request_id': share.id};
  if (tool == pendingRead || tool == confirmOffer || tool == dismissOffer) {
    final saved = await SavedForward.save(share);
    if (tool == pendingRead) return args;
    await saved.link();
    return tool == confirmOffer ? saved.confirmation : saved.dismissal;
  }
  final user = await share.recipient();
  if (tool == markRead) {
    final other = await PeopleReadPgFixture(
      actor.mcp,
    ).createRequest(user, 'Unpack the desk');
    await getIt<ForwardCase>().forward(
      senderId: user,
      beaconId: other,
      recipientIds: [grantOwner],
    );
    return {'request_id': other};
  }
  await share.forward(user, preapprove: tool == revokeApproval);
  return {
    ...args,
    'recipient_id': user,
    if (tool == updateShare) 'note': 'Bring a cart',
  };
}
