import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart' show tokenScopes;
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_phantom_lifecycle_tools.dart';
import 'mcp_tool_error_fixture.dart';
import 'mcp_transport_fixture.dart';

export '../grants/agent_grants_pg_fixture.dart';
export 'mcp_knowledge_pg_fixture.dart'
    show
        KnowledgeViewer,
        knowledgeHasuraSkipReason,
        refusal,
        startKnowledgeHasura;
export 'mcp_people_read_pg_fixture.dart'
    show
        JsonObject,
        PeopleReadPgFixture,
        callPeopleReadTool,
        jsonRows,
        readText;
export 'mcp_pg_fixture.dart' show McpPgFixture, expectMcpScopeDenial;
export 'mcp_phantom_lifecycle_tools.dart';

JsonObject graphqlObject(Object? value) {
  if (value is JsonObject) return value;
  fail('Expected a GraphQL object, received ${value.runtimeType}');
}

/// One client factory per suite. Only successful tools/call results count
/// as evidence; discovery, unknown tools and denials cannot satisfy a row.
/// The exception is [foreignEntryActions], which can only ever be refused.
final class LifecycleActors {
  final successful = <String>{};

  /// Filled while the tests run, so a suite can hand it out at registration.
  final evidence = <String>{};

  // Only owner-side writes are specified to require people.write.
  Future<KnowledgeViewer> call(
    McpPgFixture mcp,
    String name, {
    bool allScopes = false,
  }) async {
    final viewer = await KnowledgeViewer.create(
      mcp,
      await PeopleReadPgFixture(mcp).createUser(name),
      scopes: allScopes ? authorizeScopes : tokenScopes,
    );
    viewer.onToolResponse = (tool, response) {
      if (response.statusCode != 200) return;
      if (jsonDecode(response.body) case {'result': final JsonObject result}) {
        if (result['isError'] != true) {
          successful.add(tool);
          evidence.add(tool);
        } else if (foreignEntryActions.contains(tool) &&
            const {
              'not_found',
              'phantom_unavailable',
            }.contains(toolErrorDetails(result)['code'])) {
          evidence.add(tool);
        }
      }
    };
    return viewer;
  }
}

Duration get invitationTtl => getIt<Env>().invitationTTL;

// Move only the request's clock. In particular do not rewrite created_at:
// that would let an implementation using wall time pass the expiry tests.
Future<void> pastExpiry(DateTime created, Future<void> Function() check) =>
    withClock(
      Clock.fixed(created.add(invitationTtl).add(const Duration(seconds: 1))),
      check,
    );

extension Lifecycle on KnowledgeViewer {
  PeopleReadPgFixture get people => PeopleReadPgFixture(mcp);

  // Use the advertised selector(s), including a whole-review action with
  // no selectors. A caller must never be able to substitute a foreign id.
  Future<JsonObject> reviewInput(String proposal) async {
    final tools = listedMcpTools(await listMcpTools(mcp.probe, token));
    final matches = tools.where((tool) => tool['name'] == acknowledge);
    expect(matches, hasLength(1), reason: 'Missing $acknowledge');
    final schema = matches.single['inputSchema']! as JsonObject;
    final properties = schema['properties']! as JsonObject;
    return {
      for (final name in properties.keys)
        if (name.toLowerCase().contains('proposal'))
          name: (properties[name]! as JsonObject)['type'] == 'array'
              ? [proposal]
              : proposal
        else if (name.toLowerCase().contains('owner'))
          name: <String>[],
    };
  }

  Future<List<JsonObject>> sql(
    String query, [
    JsonObject params = const {},
  ]) async => [
    for (final row in await mcp.oauth.query(query, params)) row.toColumnMap(),
  ];

  Future<JsonObject> snapshot(Iterable<String> tables) async => {
    for (final table in tables) table: await rows(table),
  };

  Future<Object?> mutate(
    String field,
    String arguments, [
    String selection = '',
  ]) => mcp.graphqlSuccess(
    jwt,
    'mutation { $field($arguments) $selection }',
    field,
  );

  Future<JsonObject> appInvite([String name = 'Garden helper']) async =>
      (await mutate(
            'invitationCreate',
            'addresseeName: "$name"',
            '{ id created_at }',
          ))!
          as JsonObject;

  Future<String> personalCode(String phantom) async =>
      (await mutate('phantomInviteEnsure', 'id: "$phantom"'))! as String;

  Future<JsonObject> field() async =>
      (await graph(
            'constellationField',
            'constellationField { phantoms { id pendingLinkUserId } peers { id mergedPhantomId } }',
          ))!
          as JsonObject;

  Future<JsonObject> appReview() async =>
      (await graph(
            'joinerReview',
            'joinerReview { acknowledged pendingProposals { id ownerTitle } }',
          ))!
          as JsonObject;

  Future<String> proposeThroughApp(
    String phantom,
    KnowledgeViewer account,
  ) async {
    expect(
      await mutate(
        'phantomLink',
        'phantomId: "$phantom", userId: "${account.id}"',
      ),
      isTrue,
    );
    return jsonRows(
          (await account.appReview())['pendingProposals'],
        ).single['id']!
        as String;
  }

  /// The owner may be on my Field, but their entry never is.
  Future<void> expectNotShared(String phantom, {String? visibleOwner}) async {
    final app =
        (await graph(
              'constellationField',
              'constellationField { peers { id } foreignPhantoms { id } ties { id fromId toId } }',
            ))!
            as JsonObject;
    if (visibleOwner != null) {
      expect(app['peers'], contains(containsPair('id', visibleOwner)));
    }
    expect(app['foreignPhantoms'], isEmpty);
    expect(jsonEncode(app), isNot(contains(phantom)));
  }

  /// Stores a hide made while entries were shared across owners.
  Future<void> storeHide(String phantom) => people.ownerWrite(
    id,
    'INSERT INTO public.phantom_viewer_hide (viewer_id, phantom_id) '
    'VALUES (@viewer, @phantom)',
    {'viewer': id, 'phantom': phantom},
  );

  // As in the GraphQL shared-map suite, fix the external visibility input,
  // not the authorization result (ownership, hide and blocks still apply).
  Future<void> sees(String other) => mcp.oauth.query(
    '''
INSERT INTO public.person_visible_set_cache (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (@viewer, @ctx, coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id), ARRAY[@other]::text[])
ON CONFLICT (viewer_id, ctx) DO UPDATE SET mr_epoch = excluded.mr_epoch,
  trust_gen = excluded.trust_gen, peer_ids = excluded.peer_ids
''',
    {'viewer': id, 'ctx': kConstellationContext, 'other': other},
  );

  // The grant is in allOutward mode. Consent only to this exact operation;
  // never turn a denial or a JSON-RPC error into a successful write.
  Future<JsonObject> _result(String tool, String op, JsonObject args) async {
    final input = {'operation_id': op, ...args};
    final result = requireResult(await call(tool, input));
    if (args['confirm'] != true && asksConfirmation(result)) {
      return requireResult(await call(tool, {...input, 'confirm': true}));
    }
    return result;
  }

  Future<JsonObject> apply(String tool, String op, JsonObject args) async {
    final result = await _result(tool, op, args);
    expect(result['isError'], isNot(true), reason: '$tool: $result');
    return result['structuredContent']! as JsonObject;
  }

  Future<JsonObject> denied(String tool, String op, JsonObject args) async {
    final result = await _result(tool, op, args);
    expect(result['isError'], isTrue, reason: '$tool: $result');
    final error = toolErrorDetails(result);
    expect(error['code'], isA<String>());
    expect(error['code'], isNot('confirmation_required'));
    return error;
  }
}

const claimTables = [
  'phantom',
  'invitation',
  'phantom_link_proposal',
  'phantom_merge',
  'phantom_merge_job',
  'vote_user',
  'user_trust_edge',
  'agent_operation_effect',
];
