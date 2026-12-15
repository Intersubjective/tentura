@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'agent_activity_pg_fixture.dart';

Future<void> main() => registerGrantTests('activity_owner', (fixture) {
  late RequestPgFixture writer;
  late String ownerJwt;
  late String draft;
  late String grant;
  late List<String> stored;
  late JsonObject before;

  setUp(() async {
    final api = fixture();
    writer = await api.writerFor(requestScopes);
    grant = writer.grant.id;
    draft = await writer.createDraft();
    ownerJwt = await api.humanJwt();
    stored = await api.storedActivity(grant);
    expect(stored, isNotEmpty);
    before = await writer.row(draft);
  });

  Future<void> expectUnchanged() async {
    expect(await fixture().storedActivity(grant), stored);
    expect(await writer.row(draft), before);
  }

  Future<String> ownerUndoDocument() async {
    final item = await fixture().onlyOperation(ownerJwt, grant, draftTool);
    expect(item['undoable'], isTrue);
    return undoMutation(item['id']! as String);
  }

  Future<void> undoAsOwner(String document) async {
    await fixture().expectMutationSuccess(
      ownerJwt,
      document,
      'agentOperationUndo',
    );
    await writer.expectDraftDeleted(draft);
  }

  test('another signed-in user cannot list the owner’s operations', () async {
    final api = fixture();
    final stranger = await api.humanJwt(user: await api.createUser());
    final result = await api.graphqlBody(stranger, operationsQuery(grant));
    if (result['errors'] != null) {
      expectMutationRefusedBody(result);
    } else {
      final page =
          (result['data']! as JsonObject)['agentOperations']! as JsonObject;
      expect(page['items'], isEmpty);
      expect(page['nextCursor'], isNull);
    }
    await expectUnchanged();
    final item = await api.onlyOperation(ownerJwt, grant, draftTool);
    expect(item['operationId'], 'prepare-books');
  });

  test('another signed-in user cannot undo a known operation id', () async {
    final api = fixture();
    final stranger = await api.humanJwt(user: await api.createUser());
    final document = await ownerUndoDocument();
    await api.expectMutationRefused(stranger, document);
    await expectUnchanged();
    await undoAsOwner(document);
  });

  for (final field in ['agentOperations', 'agentOperationUndo']) {
    test(
      'a live MCP bearer cannot call $field in place of a human JWT',
      () async {
        final api = fixture();
        final token = writer.grant.token;
        await api.probe.ping(token);
        final listing = field == 'agentOperations';
        final document = listing
            ? operationsQuery(grant)
            : await ownerUndoDocument();
        final denied = await api.graphql(token, document);
        expect(denied.statusCode, 401, reason: await denied.readAsString());
        await expectUnchanged();
        if (listing) {
          final item = await api.onlyOperation(ownerJwt, grant, draftTool);
          expect(item['operationId'], 'prepare-books');
        } else {
          await undoAsOwner(document);
        }
      },
    );
  }
});
