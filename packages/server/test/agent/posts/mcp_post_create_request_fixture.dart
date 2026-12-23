import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import '../requests/mcp_delegated_coordination_fixture.dart'
    show DelegatedCaller;
import '../requests/mcp_fact_fixture.dart' show FactRoom;
import '../requests/mcp_request_reuse_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart' show TrustPeoplePgFixture;

export 'package:tentura_server/domain/entity/agent_auth.dart'
    show AgentAdmissionMode, AgentConfirmMode;
export '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
export '../requests/mcp_delegated_coordination_fixture.dart'
    show DelegatedCaller;
export '../requests/mcp_request_reuse_fixture.dart';

const candidatesTool = 'tentura_post_request_candidates';
const createFromPostTool = 'tentura_post_create_request';
const inviteCandidatesTool = 'tentura_request_invite_candidates';

const growScopes = ['tentura.read', 'requests.write', 'admission.write'];
const grownTitle = 'Move the piano';

/// A Post by someone else, with [caller] as one of its members.
final class PostCircle {
  PostCircle._(this.f, this.post, this.host);

  final Lifecycle f;
  final FactRoom post;
  final KnowledgeViewer host;

  String get id => post.id;
  KnowledgeViewer get caller => f.author;

  static Future<PostCircle> create(Lifecycle f) async {
    final host = await writer(
      f.api,
      await PeopleReadPgFixture(f.api).createUser('Post host'),
      scopes: growScopes,
    );
    final post = await FactRoom.create(f.api, owner: host.id, post: true);
    await post.invite(user: f.author.id);
    await f.author.policy(scopes: growScopes);
    return PostCircle._(f, post, host);
  }

  /// A member of the Post. Whoever [speaks] is a first responder, whom any
  /// other member may invite without knowing them.
  Future<KnowledgeViewer> join(String name, {bool speaks = true}) async {
    final user = await PeopleReadPgFixture(f.api).createUser(name);
    await post.invite(user: user);
    if (speaks) await say(user, '$name can help');
    return writer(f.api, user);
  }

  Future<String> say(String user, String text, {String? replyTo}) async =>
      (await getIt<BeaconRoomCase>().createMessage(
            beaconId: id,
            userId: user,
            body: text,
            replyToMessageId: replyTo,
          ))['id']!
          as String;

  Future<void> block(String blocker, String blocked) =>
      TrustPeoplePgFixture(f.api, blocker).seedBlock(blocked);

  Future<void> closeInApp() => f.api.expectMutationSuccess(
    host.jwt,
    'mutation { postClose(id: "$id") }',
    'postClose',
  );

  Future<int> status() async =>
      (await f.api.oauth.query(
            'SELECT status FROM public.beacon WHERE id = @id',
            {'id': id},
          )).single.single!
          as int;

  Future<List<String>> children() async => [
    for (final row in await f.api.oauth.query(
      'SELECT id FROM public.beacon WHERE parent_beacon_id = @id',
      {'id': id},
    ))
      row.single! as String,
  ];

  Future<List<JsonObject>> _notices(int kind) async => [
    for (final row in await f.api.oauth.query(
      '''
SELECT system_payload->>'title' AS title, system_payload->>'reason' AS reason,
       system_payload->>'childBeaconId' AS child,
       (system_payload->>'invitedCount')::int AS invited
FROM public.beacon_room_message
WHERE beacon_id = @id AND system_message_kind = @kind ORDER BY created_at
''',
      {'id': id, 'kind': kind},
    ))
      row.toColumnMap(),
  ];

  Future<List<JsonObject>> childNotices() =>
      _notices(BeaconRoomSystemMessageKind.childCreated);
  Future<List<JsonObject>> closedNotices() =>
      _notices(BeaconRoomSystemMessageKind.postClosed);

  Future<List<JsonObject>> invitations(String child) async => [
    for (final row in await f.api.oauth.query(
      'SELECT inviter_id, invitee_id, source_post_id, status, note '
      'FROM public.beacon_author_invite WHERE beacon_id = @id '
      'ORDER BY invitee_id',
      {'id': child},
    ))
      row.toColumnMap(),
  ];
}

JsonObject growInput(
  String post, {
  String operation = 'grow-request',
  List<JsonObject> invitees = const [],
  JsonObject extra = const {},
}) => {
  'operation_id': operation,
  'post_id': post,
  'title': grownTitle,
  'description': 'Two people on Saturday',
  'needs': ['transport', 'physical_help'],
  'primary_need': 'physical_help',
  'start_at': '2027-03-06T09:00:00Z',
  'end_at': '2027-03-06T12:00:00Z',
  'invitees': invitees,
  ...extra,
};

JsonObject invitee(KnowledgeViewer person, [String? note]) => {
  'user_id': person.id,
  'note': ?note,
};

typedef Grown = ({String id, List<(Object?, Object?)> outcomes});

Grown grownFrom(http.Response response) {
  final data = expectApplied(response)['structuredContent']! as JsonObject;
  final id = data['request_id'];
  expect(id, allOf(isA<String>(), isNotEmpty));
  return (
    id: id! as String,
    outcomes: [
      for (final row in jsonRows(data['invitees']))
        (row['user_id'], row['outcome']),
    ],
  );
}

extension PostGrower on KnowledgeViewer {
  Future<Grown> grow(
    String post, {
    String operation = 'grow-request',
    List<JsonObject> invitees = const [],
    JsonObject extra = const {},
  }) async => grownFrom(
    await call(
      createFromPostTool,
      growInput(post, operation: operation, invitees: invitees, extra: extra),
    ),
  );

  Future<List<JsonObject>> pendingInvites() async => jsonRows(
    await graph(
      'myPendingAuthorInvites',
      'myPendingAuthorInvites { inviteId beaconId beaconTitle inviterId sourcePostId note }',
    ),
  );
}
