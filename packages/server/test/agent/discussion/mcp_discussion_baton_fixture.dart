import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

export '../mcp/mcp_people_read_pg_fixture.dart'
    show JsonObject, jsonRows, readText, readToolOutput;
export 'mcp_discussion_act_pg_fixture.dart';
export 'mcp_discussion_pg_fixture.dart' show DiscussionPgFixture;

const discussionAct = 'tentura_discussion_act';
const ask = 'Who can drive?';
const invalidAction = 'invalid_discussion_action';
const unavailable = 'discussion_unavailable';
typedef BatonIds = ({String id, String message});

JsonObject candidate(String id, [int? tier]) => {'user_id': id, 'tier': ?tier};

BatonIds createdBaton(http.Response response) {
  final output = requireJsonMap(expectApplied(response)['structuredContent']);
  for (final field in ['baton_id', 'message_id']) {
    expect(output[field], allOf(isA<String>(), isNotEmpty), reason: field);
  }
  return (
    id: output['baton_id']! as String,
    message: output['message_id']! as String,
  );
}

JsonObject expectPerformed(http.Response response) {
  final output = requireJsonMap(expectApplied(response)['structuredContent']);
  expect(output['performed_count'], 1);
  return output;
}

/// The asker is an ordinary admitted member, not the Request owner. Each
/// principal uses their own real OAuth grant on the same production router.
final class BatonRoom {
  BatonRoom(this.api) : people = PeopleReadPgFixture(api);

  final McpPgFixture api;
  final PeopleReadPgFixture people;
  late final String organizer;
  late final String request;
  late final DiscussionPgFixture author;
  late final DiscussionPgFixture a;
  late final DiscussionPgFixture b;

  static Future<void> register(
    String name,
    void Function(BatonRoom Function()) tests, {
    int connections = 1,
  }) => McpPgFixture.register(
    name,
    (fixture) {
      late BatonRoom room;
      setUp(() async {
        room = BatonRoom(fixture());
        room.organizer = await room.people.createUser('Anna Kim');
        room.request = await room.people.createRequest(
          room.organizer,
          'Organize transport',
        );
        room.author = await room.member('Jo Patel');
        room.a = await room.member('Alex Green');
        room.b = await room.member('Bea Lane');
      });
      tests(() => room);
    },
    connections: connections,
    contactMatchHmacKeys: '1:discussion-privacy-test-key',
  );

  Future<DiscussionPgFixture> member(
    String name, {
    bool admit = true,
    bool readOnly = false,
  }) async {
    final user = await people.createUser(name);
    final viewer = await signIn(user, readOnly: readOnly);
    if (admit) await viewer.admitCaller();
    return viewer;
  }

  Future<DiscussionPgFixture> signIn(
    String user, {
    required bool readOnly,
  }) async {
    // The test OAuth client uses a fixed state; keep previous grants active.
    await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
    final token = await people.token(
      user,
      scopes: [
        'tentura.read',
        'discussions.read',
        if (!readOnly) 'discussions.write',
      ],
    );
    final lookup = await api.oauth.lookupAccess(token);
    final grant = (id: lookup!.grant.consent.id, token: token);
    final privacy = ConfirmationPgFixture(api.oauth);
    await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
    return DiscussionPgFixture(
      RequestPgFixture(privacy, grant, user),
      organizer,
      request,
    );
  }

  Future<String> admit(String name) async {
    final id = await people.createUser(name);
    await author.admitMember(id);
    return id;
  }

  Future<void> leave(DiscussionPgFixture member) => api.oauth.query(
    'UPDATE public.beacon_participant SET room_access = @left WHERE beacon_id = @id AND user_id = @user',
    {'left': RoomAccessBits.left, 'id': request, 'user': member.caller},
  );

  JsonObject get proposal => {
    'body': ask,
    'candidates': [candidate(a.caller, 1), candidate(b.caller, 2)],
  };

  Future<BatonIds> create({
    String operation = 'ask-drivers',
    JsonObject? fields,
  }) async => createdBaton(
    await author.act('baton_create', operation, fields ?? proposal),
  );

  // Prove the reverse path too: an ask from the app is visible and actionable
  // through MCP, independently of support for creation in the dispatcher.
  Future<BatonIds> createInApp() async {
    final baton = await getIt<RoomBatonCase>().create(
      actorId: author.caller,
      beaconId: request,
      text: ask,
      candidates: [(userId: a.caller, tier: 1), (userId: b.caller, tier: 2)],
    );
    final ids = (id: baton.id, message: baton.messageId);
    expect((await author.view(ids))['status'], 'collecting');
    return ids;
  }

  Future<List<String>> recipients(BatonIds baton, String event) async =>
      (await receipts(baton, event)).values.toList();

  /// Key by receipt ID so replacing an old ask with another for the same
  /// member is observable even when the recipient list stays the same.
  Future<Map<String, String>> receipts(BatonIds baton, String event) async {
    final rows = await api.oauth.query(
      '''
SELECT o.id::text, o.account_id FROM public.notification_outbox o
JOIN public.attention_occurrence e ON e.id = o.occurrence_id
WHERE e.event_type = @event AND split_part(e.source_event_key, ':', 2) = @id
''',
      {'event': event, 'id': baton.id},
    );
    return {for (final row in rows) row[0]! as String: row[1]! as String};
  }

  // Compare full rows, not just counts: a rejected edit must not retier,
  // resolve or overwrite an answer. Include both rooms on substitution tests.
  Future<List<String>> effects() async {
    final rows = await api.oauth.query('''
SELECT row_to_json(m)::text FROM public.beacon_room_message m
UNION ALL SELECT row_to_json(b)::text FROM public.beacon_room_baton b
UNION ALL SELECT row_to_json(c)::text FROM public.beacon_room_baton_candidate c
UNION ALL SELECT row_to_json(e)::text FROM public.attention_occurrence e
UNION ALL SELECT row_to_json(r)::text FROM public.attention_occurrence_recipient r
UNION ALL SELECT row_to_json(o)::text FROM public.notification_outbox o
ORDER BY 1
''');
    return [for (final row in rows) row.single! as String];
  }

  Future<void> refuse(
    DiscussionPgFixture actor,
    String action,
    String operation,
    JsonObject fields, {
    String code = unavailable,
  }) async {
    final before = await effects();
    final response = action == 'baton_cancel'
        ? await actor.confirmCancel(operation, fields)
        : await actor.act(action, operation, fields);
    expectMcpRefusal(response, code);
    expect(await effects(), before, reason: operation);
  }
}

extension BatonViewer on DiscussionPgFixture {
  /// Cancelling is a negative action: even a negative-only grant is asked,
  /// and nothing changes before the answer.
  Future<http.Response> confirmCancel(
    String operation,
    JsonObject fields,
  ) async => data.call(
    discussionAct,
    expectConfirmationRequired(await act('baton_cancel', operation, fields)),
    {'request_id': request, 'action': 'baton_cancel', ...fields},
    confirm: true,
  );

  Future<http.Response> readRoom({bool plan = false}) => callPeopleReadTool(
    mcp,
    data.grant.token,
    plan ? 'tentura_request_plan' : 'tentura_discussion_read',
    {'request_id': request, if (!plan) 'scope': 'discussion'},
  );

  Future<List<JsonObject>> discussion() async =>
      jsonRows(readToolOutput(await readRoom())['items']);

  Future<JsonObject> message(String id) async =>
      (await discussion()).singleWhere((m) => m['id'] == id);

  /// Check every key against the same viewer's app-facing room projection.
  /// Only nested titles acquire an MCP untrusted-text envelope.
  Future<JsonObject> view(BatonIds baton) async {
    final item = await message(baton.message);
    final wire = requireJsonMap(item['baton']);
    expect(wire['id'], baton.id);
    final rows = await getIt<BeaconRoomCase>().listMessages(
      beaconId: request,
      userId: caller,
    );
    final app = rows.singleWhere((m) => m['id'] == baton.message);
    Object? unwrap(Object? value) {
      if (value is List<Object?>) return value.map(unwrap).toList();
      if (value is! JsonObject) return value;
      return value.map((key, child) {
        if (key != 'title') return MapEntry(key, unwrap(child));
        final text = requireJsonMap(child)['text']! as String;
        expect(child, readText(text));
        return MapEntry(key, text);
      });
    }

    expect(unwrap(wire), jsonDecode(app['batonDataJson']! as String));
    if (wire['viewerRole'] != 'author') {
      for (final key in [
        'candidates',
        'pairs',
        'tier',
        'eligibleCount',
        'allAnswered',
        'response',
        'respondedAt',
      ]) {
        expect(jsonEncode(wire), isNot(contains('"$key":')));
      }
    }
    return wire;
  }

  Future<void> answer(
    BatonIds baton, {
    bool willing = true,
    String? partner,
    String operation = 'answer',
  }) async {
    expectPerformed(
      await act('baton_respond', operation, {
        'baton_id': baton.id,
        'can_help': willing,
        'partner_user_id': ?partner,
      }),
    );
  }
}

Matcher answerRow(String user, int tier, String response) => allOf(
  containsPair('userId', user),
  containsPair('tier', tier),
  containsPair('response', response),
);
