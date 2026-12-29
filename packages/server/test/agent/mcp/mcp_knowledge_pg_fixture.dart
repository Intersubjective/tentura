import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';

import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/isolated_hasura_session.dart';
import '../../support/room_message_storage_fixture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_confirmation_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_tool_error_fixture.dart';

const personUpdate = 'tentura_person_update';
const privateLabels = 'tentura_person_private_labels';
const setPrivateLabels = 'tentura_person_private_labels_set';
const contextAdd = 'tentura_context_add';
const contextDelete = 'tentura_context_delete';
const contextsList = 'tentura_contexts_list';

/// The same person acting through an OAuth client and the app's JWT API.
final class KnowledgeViewer {
  KnowledgeViewer._(this.mcp, this.id, this.jwt, this.token, this.grant);

  final McpPgFixture mcp;
  final String id;
  final String jwt;
  final String token;
  final String grant;

  static Future<KnowledgeViewer> create(
    McpPgFixture mcp,
    String id, {
    List<String> scopes = tokenScopes,
  }) async {
    // The OAuth fixture uses a fixed state; clear only the previous
    // authorization transaction, never another viewer's active grant.
    await mcp.oauth.query('DELETE FROM public.oauth_authorize_tx');
    final token = await PeopleReadPgFixture(mcp).token(id, scopes: scopes);
    final lookup = await mcp.oauth.lookupAccess(token);
    final grant = lookup!.grant.consent.id;
    await ConfirmationPgFixture(mcp.oauth).setMode(
      (id: grant, token: token),
      AgentConfirmMode.allOutward,
    );
    return KnowledgeViewer._(
      mcp,
      id,
      await mcp.humanJwt(user: id),
      token,
      grant,
    );
  }

  Future<Object?> graph(String field, String selection) =>
      mcp.graphqlSuccess(jwt, '{ $selection }', field);

  Future<void> privateMutation(String document, String field) async {
    final before = await privateBoundary();
    await mcp.expectMutationSuccess(jwt, document, field);
    expect(await privateBoundary(), before, reason: '$field must stay private');
  }

  void Function(String tool, http.Response response)? onToolResponse;

  /// A challenge isn't a validation result. Follow it with the same arguments
  /// and operation ID, leaving JSON-RPC errors intact for the caller.
  Future<http.Response> callWithApproval(String tool, JsonObject args) async {
    final response = await call(tool, args);
    final body = jsonDecode(response.body) as JsonObject;
    if (body['result'] case final JsonObject result
        when asksConfirmation(result)) {
      return call(tool, {...args, 'confirm': true});
    }
    return response;
  }

  Future<http.Response> call(String tool, [JsonObject args = const {}]) async {
    final response = await callPeopleReadTool(mcp, token, tool, args);
    onToolResponse?.call(tool, response);
    return response;
  }

  Future<JsonObject> read(String tool, [JsonObject args = const {}]) async =>
      readToolOutput(await call(tool, args));

  Future<JsonObject> person(String subject) =>
      read(personGetTool, {'person_id': subject});

  Future<int> usage() async =>
      (await mcp.oauth.query(
            'SELECT coalesce(sum(units), 0)::bigint FROM public.agent_budget_usage '
            'WHERE grant_id = @grant::uuid',
            {'grant': grant},
          )).single.single!
          as int;

  Future<List<Object?>> rows(String table) async => [
    for (final row in await mcp.oauth.query(
      'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
    ))
      row.single,
  ];

  // Compare complete rows, not just counts: replacing another person's
  // notification or changing a trust weight is also an outward effect.
  Future<JsonObject> privateBoundary() async => {
    'units': await usage(),
    for (final table in [
      'user_trust_edge',
      'notification_outbox',
      'attention_occurrence',
      'attention_occurrence_recipient',
      'attention_channel_delivery',
      'inbox_item',
      'beacon_activity_event',
    ])
      table: await rows(table),
  };

  Future<JsonObject> write(
    String tool,
    String operation,
    JsonObject args, {
    bool destructive = false,
  }) async {
    final before = await privateBoundary();
    final input = {'operation_id': operation, ...args};
    var result = requireResult(await call(tool, input));
    if (destructive && asksConfirmation(result)) {
      expect(await privateBoundary(), before);
      result = requireResult(await call(tool, {...input, 'confirm': true}));
    }
    expect(result['isError'], isNot(true), reason: '$operation: $result');
    expect(
      await privateBoundary(),
      before,
      reason: '$operation must stay private',
    );
    return result['structuredContent']! as JsonObject;
  }

  Future<void> update(
    String subject,
    String operation,
    JsonObject fields,
  ) async {
    final result = await write(personUpdate, operation, {
      'person_id': subject,
      ...fields,
    });
    expect(result, containsPair('person_id', subject));
  }
}

JsonObject refusal(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final details = toolErrorDetails(result);
  expect(details['code'], isA<String>().having((s) => s, 'reason', isNotEmpty));
  return details;
}

Future<McpPgFixture> startWithAvatarStorage(
  DisposablePgTarget target,
  RoomMediaMemoryStorage storage,
) async {
  final oauth = await OAuthAuthorizeFixture.start(
    target,
    setUpDatabase: (target) async {
      final writer = await setUpAgentClientDatabase(
        target,
        maxConnectionCount: 1,
        oauthPreloadEnabled: false,
      );
      await getIt.unregister<RemoteStoragePort>();
      getIt.registerSingleton<RemoteStoragePort>(storage);
      return writer;
    },
  );
  return McpPgFixture(oauth, requestContext: const {});
}

/// `skip:` value for every test that calls [startKnowledgeHasura]: it runs
/// wherever Docker is available (the CI pg shards require it) and is skipped
/// elsewhere with this reason.
Future<String?> knowledgeHasuraSkipReason() =>
    IsolatedHasuraSession.skipReasonWithoutDocker();

/// Run UI reads as the same user on the suite's isolated database. Register
/// the calling test with `skip: await knowledgeHasuraSkipReason()`.
Future<
  Future<JsonObject> Function(KnowledgeViewer, String, {JsonObject variables})
>
startKnowledgeHasura(McpPgFixture mcp) async {
  final session = await IsolatedHasuraSession.start(
    databaseEnv: mcp.oauth.target.databaseEnv,
    jwtPublicPem: Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
  );
  addTearDown(session.stop);
  await session.applyRepoMetadata();
  Future<JsonObject> graph(
    KnowledgeViewer viewer,
    String query, {
    JsonObject variables = const {},
  }) async {
    final reply = await http.post(
      Uri.parse('${session.baseUrl}/v1/graphql'),
      headers: {
        'authorization': 'Bearer ${viewer.jwt}',
        'content-type': 'application/json',
      },
      body: jsonEncode({'query': query, 'variables': variables}),
    );
    expect(reply.statusCode, 200, reason: reply.body);
    final body = jsonDecode(reply.body) as JsonObject;
    expect(body['errors'], isNull, reason: reply.body);
    return body['data']! as JsonObject;
  }

  return graph;
}
