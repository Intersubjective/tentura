import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

// The caller-supplied operationId is scoped to a grant and tool. Always pass
// the server's opaque activity id back to undo, not that replay key.
String operationsQuery(String grant, {String? cursor, bool names = false}) =>
    '''
{
  agentOperations(grantId: ${jsonEncode(grant)}
    ${cursor == null ? '' : 'cursor: ${jsonEncode(cursor)}'}) {
    items { id operationId tool undoable ${names ? 'effects { entityId name }' : ''} }
    nextCursor
  }
}
''';

String undoMutation(String id) =>
    'mutation { agentOperationUndo(id: ${jsonEncode(id)}) }';

extension ActivityApi on McpPgFixture {
  Future<JsonObject> activity(
    String jwt,
    String grant, {
    String? cursor,
    bool names = false,
  }) async {
    final page = await graphqlSuccess(
      jwt,
      operationsQuery(grant, cursor: cursor, names: names),
      'agentOperations',
    );
    expect(page, isA<JsonObject>());
    return page! as JsonObject;
  }

  Future<JsonObject> onlyOperation(
    String jwt,
    String grant,
    String tool, {
    bool names = false,
  }) async {
    final page = await activity(jwt, grant, names: names);
    final rows = jsonRows(page['items']);
    expect(rows, [containsPair('tool', tool)]);
    expect(rows.single['id'], allOf(isA<String>(), isNotEmpty));
    return rows.single;
  }

  Future<List<String>> storedActivity(String grant) async => [
    for (final row in await oauth.query(
      '''
SELECT to_jsonb(o)::text FROM public.agent_operation o WHERE grant_id = @grant::uuid
UNION ALL
SELECT to_jsonb(e)::text FROM public.agent_operation_effect e WHERE grant_id = @grant::uuid
ORDER BY 1
''',
      {'grant': grant},
    ))
      row.single! as String,
  ];

  Future<RequestPgFixture> writerFor(
    List<String> scopes, {
    String owner = grantOwner,
  }) async {
    final token = await PeopleReadPgFixture(this).token(owner, scopes: scopes);
    final active = await oauth.lookupAccess(token);
    final grant = (id: active!.grant.consent.id, token: token);
    final privacy = ConfirmationPgFixture(oauth);
    await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
    return RequestPgFixture(privacy, grant, owner);
  }
}

const draftTool = 'tentura_request_draft';

extension ActivityWriter on RequestPgFixture {
  Future<String> createDraft() async {
    final result = expectApplied(
      await call(draftTool, 'prepare-books', {
        'title': 'Move the donated books',
        'description': 'Help take the boxes to the library.',
      }),
    );
    final id =
        (result['structuredContent']! as JsonObject)['request_id']! as String;
    expect((await row(id))['status'], BeaconStatus.draft.smallintValue);
    return id;
  }

  Future<void> expectDraftDeleted(String id) async {
    final rows = await mcp.oauth.query(
      'SELECT status FROM public.beacon WHERE id = @id',
      {'id': id},
    );
    expect(
      rows.map((row) => row.single),
      anyOf(isEmpty, [BeaconStatus.deleted.smallintValue]),
    );
  }
}
