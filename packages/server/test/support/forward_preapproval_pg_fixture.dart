import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/utils/id.dart';

import '../agent/grants/agent_grants_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';

/// The grant harness also provides the app's human JWT and real V2 router.
final class ForwardShare {
  ForwardShare._(this.api, this.id, this.authorJwt);

  final McpPgFixture api;
  final String id;
  final String authorJwt;

  static Future<ForwardShare> create(McpPgFixture api) async {
    final id = generateId('B');
    await api.oauth.query(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, published_at)
VALUES (@id, @author, 'Move a desk', 'Saturday', 0, 0, 1, now())
''',
      {'id': id, 'author': grantOwner},
    );
    return ForwardShare._(api, id, await api.humanJwt());
  }

  Future<String> recipient({String sender = grantOwner}) async {
    final user = await api.createUser();
    await api.oauth.query(
      '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@sender, @user, 1), (@user, @sender, 1)
''',
      {'sender': sender, 'user': user},
    );
    return user;
  }

  Future<String> phantom() async =>
      (await api.graphqlSuccess(
            authorJwt,
            'mutation { phantomCreate(name: "Desk mover") }',
            'phantomCreate',
          ))!
          as String;

  String forwardDocument(String user, {bool preapprove = false}) =>
      '''
mutation {
  beaconForward(id: "$id", recipientIds: ["$user"]
    ${preapprove ? 'preapprove: true' : ''}) { deliveredRecipientIds }
}
''';

  Future<void> forward(
    String user, {
    bool preapprove = false,
    bool reshare = false,
    String? jwt,
  }) async {
    final result = await api.graphqlSuccess(
      jwt ?? authorJwt,
      forwardDocument(user, preapprove: preapprove),
      'beaconForward',
    );
    if (!reshare) expect(result, containsPair('deliveredRecipientIds', [user]));
  }

  String revokeDocument(String edgeId) =>
      'mutation { beaconForwardPreapprovalRevoke(id: "$edgeId") }';

  Future<void> revoke(String edgeId) => api.expectMutationSuccess(
    authorJwt,
    revokeDocument(edgeId),
    'beaconForwardPreapprovalRevoke',
  );

  Future<void> offer(String user) async => api.expectMutationSuccess(
    await api.humanJwt(user: user),
    'mutation { beaconOfferHelp(id: "$id", message: "I can help") }',
    'beaconOfferHelp',
  );

  /// Include cancelled rows: replacing an existing share must not pass as an
  /// in-place upgrade just because the replacement is the only active edge.
  Future<Map<String, Object?>> edge(String user) async {
    final rows = await api.oauth.query(
      '''
SELECT * FROM public.beacon_forward_edge
WHERE beacon_id = @id AND sender_id = @author AND recipient_id = @user
''',
      {'id': id, 'author': grantOwner, 'user': user},
    );
    expect(rows, hasLength(1));
    return rows.single.toColumnMap();
  }

  Future<void> expectOffer(
    String user, {
    required bool admitted,
    String admissionActor = grantOwner,
  }) async {
    final rows = await api.oauth.query(
      '''
SELECT o.status, coalesce(p.room_access = @admitted, false) AS admitted,
       c.author_user_id, c.response_type, a.actor_user_id, a.action
FROM public.beacon_help_offer o
LEFT JOIN public.beacon_participant p USING (beacon_id, user_id)
LEFT JOIN public.beacon_help_offer_coordination c
  ON c.offer_beacon_id = o.beacon_id AND c.offer_user_id = o.user_id
LEFT JOIN public.beacon_help_offer_admission_event a
  ON a.beacon_id = o.beacon_id AND a.offer_user_id = o.user_id
WHERE o.beacon_id = @id AND o.user_id = @user
''',
      {'id': id, 'user': user, 'admitted': RoomAccessBits.admitted},
    );
    expect(rows, hasLength(1), reason: 'One offer and no duplicate admission');
    expect(rows.single.toList(), [
      0,
      admitted,
      if (admitted) ...[
        grantOwner,
        CoordinationResponseType.useful.smallintValue,
        admissionActor,
        HelpOfferAdmissionAction.accept.smallintValue,
      ] else ...[
        null,
        null,
        null,
        null,
      ],
    ]);
  }
}
