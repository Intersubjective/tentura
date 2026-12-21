import 'dart:convert';

import 'package:http/http.dart' show Response;
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/invite_genealogy/invite_genealogy_node_key.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';
import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart' show FieldApp;
import 'mcp_people_read_pg_fixture.dart' show readToolOutput;
import 'mcp_phantom_lifecycle_fixture.dart';
import 'mcp_transport_fixture.dart';

export 'package:tentura_server/utils/id.dart' show generateId;

export 'mcp_field_tags_fixture.dart' show FieldApp, ids;
export 'mcp_network_tools.dart';
export 'mcp_phantom_lifecycle_fixture.dart'
    show
        JsonObject,
        KnowledgeViewer,
        Lifecycle,
        LifecycleActors,
        jsonRows,
        refusal;

Future<void> networkTests(
  String name,
  LifecycleActors actor,
  void Function(KnowledgeViewer Function()) tests, {
  Future<void> Function()? beforeStart,
}) => McpPgFixture.register(name, beforeStart: beforeStart, (fixture) {
  // Supply just the external ranking feed. The same SQL visibility, blocks,
  // explicit marks and access guards serve both HTTP interfaces.
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
  late KnowledgeViewer me;
  setUp(() async {
    me = await actor(fixture(), 'Network viewer', allScopes: true);
    await me.born(me.id, DateTime.utc(2020));
  });
  tests(() => me);
});

DateTime utc(Object? raw) {
  expect(
    raw,
    isA<String>().having(
      (s) => s,
      'UTC timestamp',
      matches(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|\+00:00)$'),
    ),
  );
  return DateTime.parse(raw! as String);
}

List<String> personIds(Object? rows) => [
  for (final row in rows! as List<Object?>)
    if (row is JsonObject)
      (row['personId'] ?? row['userId'] ?? row['id'])! as String
    else
      row! as String,
];

void noScores(Object? value) {
  if (value is JsonObject) {
    for (final entry in value.entries) {
      expect(
        entry.key,
        isNot(matches(RegExp('score|merit_?rank', caseSensitive: false))),
      );
      noScores(entry.value);
    }
  } else if (value is List) {
    value.forEach(noScores);
  } else if (value is num) {
    // Distinctive raw numbers returned by installForwardGraph.
    expect(value, isNot(isIn([0.618, 0.723])));
  }
}

JsonObject networkOutput(
  String tool,
  Response response, [
  Iterable<String> absent = const [],
]) {
  final result = readToolOutput(response);
  for (final secret in absent) {
    expect(response.body, isNot(contains(secret)), reason: tool);
  }
  return result;
}

extension Network on KnowledgeViewer {
  // Check the whole wire envelope on successes, refusals and invalid params.
  // Successful text content must also equal structuredContent (readToolOutput).
  Future<Response> networkCall(
    String tool, [
    JsonObject args = const {},
  ]) async {
    final response = await call(tool, args);
    if (response.statusCode == 200) {
      noScores(jsonDecode(response.body));
    }
    expect(
      response.body,
      isNot(
        matches(
          RegExp(
            r'merit_?rank|(?<![\d:])0\.(?:618|723)\b',
            caseSensitive: false,
          ),
        ),
      ),
    );
    return response;
  }

  Future<JsonObject> network(
    String tool, [
    JsonObject args = const {},
    Iterable<String> absent = const [],
  ]) async {
    final response = await networkCall(tool, args);
    return networkOutput(tool, response, absent);
  }

  Future<void> invalid(String tool, JsonObject args) async {
    final response = await networkCall(tool, args);
    expectMcpError(response, -32602);
    expect((jsonDecode(response.body) as JsonObject)['error'], {
      'code': -32602,
      'message': 'Invalid params',
    }, reason: '$tool: $args');
  }

  Future<void> born(String user, DateTime at) => mcp.oauth.query(
    'UPDATE public."user" SET created_at = @at WHERE id = @user',
    {'at': at, 'user': user},
  );

  Future<void> joined(String parent, String child, DateTime at) async {
    await born(child, at);
    String key(String user) =>
        InviteGenealogyNodeKey.derive(userId: user, env: getIt<Env>());
    await mcp.oauth.query(
      '''
INSERT INTO public.invite_genealogy (ancestor_node_key, descendant_node_key,
 ancestor_user_id, descendant_user_id, ancestor_user_created_at,
 descendant_user_created_at, created_at)
SELECT @a, @d, id, @child, created_at, @at, @at FROM public."user" WHERE id = @parent
''',
      {
        'a': key(parent),
        'd': key(child),
        'parent': parent,
        'child': child,
        'at': at,
      },
    );
  }

  Future<String> invitee(String name, DateTime at) async {
    final child = await mutual(name);
    await joined(id, child, at);
    return child;
  }

  Future<void> visibleTo(String viewer, String peer) => mcp.oauth.query(
    "INSERT INTO test_scores VALUES (@viewer, @peer, '')",
    {'viewer': viewer, 'peer': peer},
  );

  Future<void> derived(String from, String to) => mcp.oauth.query(
    '''
INSERT INTO public.user_trust_edge (subject, object, trust_w, target_w)
VALUES (@from, @to, 1, 1) ON CONFLICT (subject, object) DO UPDATE SET trust_w=1, target_w=1
''',
    {'from': from, 'to': to},
  );

  Future<void> block(String peer, {required bool byViewer}) => mcp.oauth.query(
    'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@a,@b,@a)',
    {'a': byViewer ? id : peer, 'b': byViewer ? peer : id},
  );

  Future<void> admit(String request, String helper) => mcp.oauth.query(
    'INSERT INTO public.beacon_participant (beacon_id,user_id,role,status,room_access) VALUES (@b,@u,2,0,3)',
    {'b': request, 'u': helper},
  );

  Future<void> forward(String request, String recipient) => mcp.oauth.query(
    'INSERT INTO public.beacon_forward_edge (id,beacon_id,sender_id,recipient_id) VALUES (@id,@b,@u,@r)',
    {'id': generateId('F'), 'b': request, 'u': id, 'r': recipient},
  );
}
