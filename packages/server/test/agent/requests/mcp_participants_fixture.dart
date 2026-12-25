import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_coverage_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart' show KnowledgeViewer;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

// Like PostAction, use the inventory's public spelling and probe the HTTP
// dispatcher even when the action has not yet been registered.
enum ParticipantAction {
  offers('HelpOffersWithCoordination', 'tentura_request_offers'),
  fetched('HelpOffersFetch', 'tentura_help_offers'),
  mine('MyHelpOffer', 'tentura_my_help_offer'),
  roster('BeaconAdmittedHelpersRoster', 'tentura_request_roster'),
  members('BeaconParticipantList', 'tentura_request_participants'),
  access('ParticipantRoomAccess', 'tentura_participant_room_access'),
  offer('BeaconParticipantOfferHelp', offerHelpTool),
  standby('BeaconHelpOfferKeepStandby', acceptTool),
  label('BeaconHelpOfferRoleLabelSet', 'tentura_offer_role_label_set'),
  declineRest('DeclineRemainingHelpOffers', 'tentura_offer_decline_remaining'),
  respond('SetCoordinationResponse', 'tentura_coordination_response_set'),
  release('BeaconReleaseCommitment', 'tentura_commitment_release');

  const ParticipantAction(String operation, this.probe) : id = 'gql.$operation';
  final String id;
  final String probe;
  String get tool => _tools[id]?.firstOrNull ?? probe;
}

final _tools = {
  for (final row in inventoryRows(readInventory()))
    row['id']: names(row, 'tools'),
};

const participantReads = [
  ParticipantAction.offers,
  ParticipantAction.fetched,
  ParticipantAction.mine,
  ParticipantAction.roster,
  ParticipantAction.members,
  ParticipantAction.access,
];

JsonObject responseArgs(AdmissionOffer offer, {bool invite = false}) => {
  ...offer.args,
  'response_type': CoordinationResponseType.useful.smallintValue,
  'invite_to_room': invite,
  'remove_from_room': false,
};

extension ParticipantSetup on AdmissionOffer {
  Future<KnowledgeViewer> viewer(String user) => KnowledgeViewer.create(
    data.mcp,
    user,
    scopes: authorizeScopes,
  );

  Future<String> recipient(String name) async {
    final user = await PeopleReadPgFixture(data.mcp).createUser(name);
    await forwardTo(id, user);
    return user;
  }

  Future<void> forwardTo(String request, String user) async {
    await data.mcp.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @user)
''',
      {'id': request, 'author': author, 'user': user},
    );
  }

  Future<String> volunteer(String name, {bool admit = false}) async {
    final user = await recipient(name);
    await getIt<HelpOfferCase>().offerHelp(
      beaconId: id,
      userId: user,
      message: offerNote,
    );
    if (admit) {
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: id,
        offerUserId: user,
        actorUserId: author,
      );
    }
    return user;
  }

  Future<String> steward() async {
    final user = await PeopleReadPgFixture(data.mcp).createUser('Steward');
    final args = {'id': id, 'user': user};
    await data.mcp.oauth.query('''
INSERT INTO public.beacon_steward (beacon_id, user_id) VALUES (@id, @user)
''', args);
    await data.mcp.oauth.query('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @user, ${BeaconParticipantRoleBits.steward}, ${RoomAccessBits.admitted})
ON CONFLICT (beacon_id, user_id) DO UPDATE SET role = EXCLUDED.role, room_access = EXCLUDED.room_access
''', args);
    return user;
  }

  Future<List<JsonObject>> appOffers({String? asUser}) async => jsonRows(
    await data.mcp.graphqlSuccess(
      await data.mcp.humanJwt(user: asUser ?? author),
      '{ helpOffersWithCoordination(id: "$id") { $offerFields } }',
      'helpOffersWithCoordination',
    ),
  );

  Future<JsonObject> appOffer({String? asUser}) async => (await appOffers(
    asUser: asUser,
  )).singleWhere((row) => row['userId'] == helper);

  // Include response upserts and author attention settlement (standby), which
  // need not change either the offer row or the participant row.
  Future<JsonObject> effects({bool operations = false}) async => {
    ...await snapshot(),
    for (final table in [
      'beacon_help_offer_coordination',
      'notification_outbox',
      if (operations) ...['agent_operation', 'agent_operation_effect'],
    ])
      table: [
        for (final row in await data.mcp.oauth.query(
          'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
        ))
          row.single,
      ],
  };

  Future<void> changePolicy(
    AgentAdmissionMode mode, {
    AgentConfirmMode confirmMode = AgentConfirmMode.negativeOnly,
  }) async {
    final api = data.mcp;
    final jwt = await api.humanJwt(user: author);
    final grant = data.grant.id;
    await api.expectMutationSuccess(
      jwt,
      updateGrant(
        grant,
        [...requestScopes, 'admission.write'],
        version: await api.grantVersion(jwt, grant),
        admissionMode: mode,
        confirmMode: confirmMode,
      ),
      'agentGrantUpdate',
    );
  }

  Future<void> expectListed(String tool) async {
    final list = await listMcpTools(data.mcp.probe, data.grant.token);
    expect(listedMcpToolNames(list), contains(tool));
  }

  Future<JsonObject> confirm(
    String tool,
    JsonObject args, {
    String operation = 'decide',
  }) async {
    final before = await effects();
    final key = expectConfirmationRequired(
      await data.call(tool, operation, args),
    );
    expect(
      await effects(),
      before,
      reason: 'Preview must not mutate the Request',
    );
    return expectApplied(await data.call(tool, key, args, confirm: true));
  }

  Future<void> expectRejectedWrite(
    String tool,
    JsonObject args, {
    bool invalidParams = false,
  }) async {
    final before = await effects();
    var reply = await data.call(tool, 'reject', args);
    await expectListed(tool); // An unknown tool also returns -32602.
    if (!invalidParams &&
        asksConfirmation(
          (jsonDecode(reply.body) as JsonObject)['result'] as JsonObject?,
        )) {
      final key = expectConfirmationRequired(reply);
      expect(await effects(), before);
      reply = await data.call(tool, key, args, confirm: true);
    }
    if (invalidParams ||
        (jsonDecode(reply.body) as JsonObject).containsKey('error')) {
      expectMcpError(reply, -32602);
    } else {
      expectAdmissionRefused(expectDocumentedCode(reply));
    }
    expect(await effects(), before);
  }
}

const offerFields =
    'userId status roleLabel roomAccess responseType stakeState '
    'offerKind backupDecisionPending admissionAction lastDeclineReason lastRemoveReason';

Future<http.Response> participantRead(
  KnowledgeViewer viewer,
  ParticipantAction action,
  String id, {
  String? target,
}) => viewer.call(action.tool, {
  'request_id': id,
  if (action == ParticipantAction.access) 'user_id': target ?? viewer.id,
});

// Normalize wire spelling and untrusted text envelopes, not row membership.
Object? field(JsonObject row, String name) {
  final snake = name.replaceAllMapped(
    RegExp('[A-Z]'),
    (m) => '_${m[0]!.toLowerCase()}',
  );
  final value = row.containsKey(name) ? row[name] : row[snake];
  if (value case {'text': final String text}) {
    expect(value, containsPair('untrusted', true));
    return text;
  }
  return value;
}

List<JsonObject> participantRows(JsonObject output, ParticipantAction action) {
  final key = switch (action) {
    ParticipantAction.mine => 'offer',
    ParticipantAction.roster => 'admittedHelpers',
    ParticipantAction.members => 'participants',
    ParticipantAction.access => 'roomAccess',
    _ => 'offers',
  };
  if (action == ParticipantAction.access && !output.containsKey('items')) {
    expect(output.keys, anyOf(contains('roomAccess'), contains('room_access')));
    return field(output, key) == null ? [] : [output];
  }
  final items = output['items'] ?? field(output, key);
  if (action == ParticipantAction.mine && output.containsKey('offer')) {
    return items == null ? [] : [items as JsonObject];
  }
  expect(items, isA<List<Object?>>(), reason: '$action: $output');
  return [
    for (final item in items! as List<Object?>)
      if (action == ParticipantAction.roster && item is String)
        {'userId': item}
      else
        item! as JsonObject,
  ];
}

Future<List<JsonObject>> readRows(
  KnowledgeViewer viewer,
  ParticipantAction action,
  String id, {
  String? target,
}) async => participantRows(
  readToolOutput(await participantRead(viewer, action, id, target: target)),
  action,
);

// The three client operations routed to Hasura, selecting only the fields
// under comparison (no profile scores or external MeritRank dependency).
typedef AppGraph =
    Future<JsonObject> Function(
      KnowledgeViewer,
      String, {
      JsonObject variables,
    });

Future<List<String>> appRoster(
  AppGraph graph,
  KnowledgeViewer viewer,
  String id,
) async {
  final result = await graph(
    viewer,
    r'''
query BeaconAdmittedHelpersRoster($id: String!) {
  beacon_by_pk(id: $id) { id admitted_helpers(order_by: {user_id: asc}) { user { id } } }
}''',
    variables: {'id': id},
  );
  final request = result['beacon_by_pk']! as JsonObject;
  expect(request['id'], id);
  return [
    for (final row in jsonRows(request['admitted_helpers']))
      (row['user']! as JsonObject)['id']! as String,
  ];
}

Future<List<Object?>> appAccess(
  AppGraph graph,
  KnowledgeViewer viewer,
  String id,
  String target,
) async {
  final result = await graph(
    viewer,
    r'''
query ParticipantRoomAccess($beaconId: String!, $userId: String!) {
  beacon_participant(where: {beacon_id: {_eq: $beaconId}, user_id: {_eq: $userId}}) {
    id room_access
  }
}''',
    variables: {'beaconId': id, 'userId': target},
  );
  return [
    for (final row in jsonRows(result['beacon_participant']))
      row['room_access'],
  ];
}

// Capture both transports at each transition before checking the sequence.
// This also exercises the reverse mutation and retries when a read is missing.
typedef Membership = ({
  List<String> appMembers,
  List<Object?> appRoomAccess,
  http.Response mcpRoster,
  http.Response mcpAccess,
});

Future<Membership> readMembership(
  AppGraph graph,
  KnowledgeViewer viewer,
  String id,
  String target,
) async => (
  appMembers: await appRoster(graph, viewer, id),
  appRoomAccess: await appAccess(graph, viewer, id, target),
  mcpRoster: await participantRead(viewer, ParticipantAction.roster, id),
  mcpAccess: await participantRead(
    viewer,
    ParticipantAction.access,
    id,
    target: target,
  ),
);

void expectMembership(
  Membership state,
  String target, {
  required bool admitted,
}) {
  expect(state.appMembers.contains(target), admitted);
  expect(state.appRoomAccess.contains(RoomAccessBits.admitted), admitted);
  final roster = participantRows(
    readToolOutput(state.mcpRoster),
    ParticipantAction.roster,
  );
  final ids = roster.map((r) => field(r, 'userId'));
  expect(ids.contains(target), admitted);
  expect(ids, unorderedEquals(state.appMembers));
  final access = participantRows(
    readToolOutput(state.mcpAccess),
    ParticipantAction.access,
  );
  final bits = access.map((r) => field(r, 'roomAccess'));
  expect(bits.contains(RoomAccessBits.admitted), admitted);
  expect(bits, state.appRoomAccess);
}
