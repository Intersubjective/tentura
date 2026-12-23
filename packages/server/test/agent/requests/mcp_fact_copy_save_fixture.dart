import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_fact_write_fixture.dart';

export 'mcp_fact_write_fixture.dart';

const copyFact = 'tentura_fact_copy';
const saveFact = 'tentura_fact_save';
const unsaveFact = 'tentura_fact_unsave';
const savedFacts = 'tentura_facts_saved';
const copySaveActions = {
  'gql.BeaconFactCardCopy': copyFact,
  'gql.BeaconFactCardSave': saveFact,
  'gql.BeaconFactCardUnsave': unsaveFact,
  'gql.BeaconFactCardSavedList': savedFacts,
};

extension FactPointers on KnowledgeViewer {
  Future<List<JsonObject>> appSaved() async => jsonRows(
    await graph('BeaconFactCardSavedList', '''
BeaconFactCardSavedList {
  factCardId available beaconId beaconKind factText attachmentsJson
}'''),
  );

  Future<List<JsonObject>> saved() async =>
      jsonRows((await read(savedFacts))['items']);

  Future<void> appSave(String room, String fact) => mcp.expectMutationSuccess(
    jwt,
    'mutation { BeaconFactCardSave(beaconId:"$room",factCardId:"$fact") }',
    'BeaconFactCardSave',
  );

  Future<void> appUnsave(String fact) => mcp.expectMutationSuccess(
    jwt,
    'mutation { BeaconFactCardUnsave(factCardId:"$fact") }',
    'BeaconFactCardUnsave',
  );

  Future<http.Response> unsave(String fact, String operation) =>
      call(unsaveFact, {'fact_id': fact, 'operation_id': operation});

  Future<void> exhaustBudget() async {
    await mcp.oauth.query(
      '''
INSERT INTO public.agent_budget_usage(grant_id, utc_day, units)
VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 200)''',
      {'grant': grant},
    );
    expect(await usage(), 200);
  }
}

extension FactTransfer on FactSession {
  Future<String> createCopy(String source) async {
    final result = await apply(copyFact, {'fact_id': source});
    expect(result['outcome'], 'created');
    expect(result['fact_id'], allOf(isNotEmpty, isNot(source)));
    return result['fact_id']! as String;
  }

  // Compare persisted content and storage, not upload quota reservations.
  Future<JsonObject> content() async =>
      (await effects())..remove('uploadBytes');
}

Future<void> removeHelper(FactRoom room, String helper) async {
  await getIt<CoordinationCase>().removeFromRoom(
    beaconId: room.id,
    offerUserId: helper,
    actorUserId: room.author,
    reason: 'Finished helping',
  );
}

void expectUnavailable(http.Response response, List<String> secrets) {
  expectMcpRefusal(response, 'request_unavailable');
  absent(response.body, secrets);
}
