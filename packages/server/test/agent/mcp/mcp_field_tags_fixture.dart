import 'package:test/test.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

export 'mcp_field_tags_tools.dart';
export 'mcp_phantom_lifecycle_fixture.dart'
    show
        JsonObject,
        KnowledgeViewer,
        Lifecycle,
        LifecycleActors,
        jsonRows,
        readText;
export 'mcp_transport_fixture.dart'
    show expectMcpError, listMcpTools, listedMcpTools;

// A fresh principal per example, including when several suites run in one
// isolate. LifecycleActors records successful HTTP results for evidence.
Future<void> fieldTests(
  String name,
  LifecycleActors actor,
  void Function(KnowledgeViewer Function() owner) tests,
) => McpPgFixture.register(name, (fixture) {
  late KnowledgeViewer owner;
  setUp(() async {
    owner = await actor(fixture(), 'Field owner', allScopes: true);
  });
  tests(() => owner);
});

List<String> ids(Object? rows, [String key = 'id']) => [
  for (final row in jsonRows(rows)) row[key]! as String,
];

// A null or malformed UI response is a fixture failure, not an empty result.
T appResult<T extends Object>(Object? result) {
  if (result is T) return result;
  fail('Expected GraphQL result of type $T, received $result');
}

extension FieldApp on KnowledgeViewer {
  Future<String> discoverableRequest(String author, String title) async {
    final request = await people.createRequest(author, title);
    await mcp.oauth.query(
      'UPDATE public.beacon SET is_discoverable = true WHERE id = @id',
      {'id': request},
    );
    return request;
  }

  Future<String> mutual(String name) async {
    final peer = await people.createUser(name);
    await people.voteFor(id, peer);
    await people.voteFor(peer, id);
    return peer;
  }

  Future<void> blockedBy(String peer) => mcp.oauth.query(
    'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
    'VALUES (@peer, @viewer, @peer)',
    {'peer': peer, 'viewer': id},
  );

  Future<List<JsonObject>> appRows(String field, String selection) async =>
      jsonRows(await graph(field, '$field $selection'));

  Future<void> appPlace(String person, double x, double y) async {
    final result = appResult<JsonObject>(
      await mutate(
        'constellationAnchorsApply',
        '''
ops: [{clientOpId: "place-$person-${x.toInt()}", kind: UPSERT,
 targetKind: PHANTOM, targetId: "$person",
 position: {xUnits: $x, yUnits: $y, coordinateSpaceVersion: 1}}]''',
        '{ results { status reason } }',
      ),
    );
    expect(
      jsonRows(result['results']).single['status'],
      'OK',
      reason: '$result',
    );
  }

  Future<List<JsonObject>> appMemberships() =>
      appRows('personTagMemberships', '{ tagId personIds }');

  Future<void> expectReplay(
    String tool,
    String op,
    JsonObject input,
    JsonObject result,
    List<String> tables,
  ) async {
    final audit = await sql(
      'SELECT state FROM public.agent_operation WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @op',
      {'grant': grant, 'tool': tool, 'op': op},
    );
    expect(audit, [
      {'state': 'done'},
    ]);
    final watched = ['agent_operation', 'agent_operation_effect', ...tables];
    final before = await snapshot(watched);
    expect(await apply(tool, op, input), result);
    expect(await snapshot(watched), before);
  }
}
