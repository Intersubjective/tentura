import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/plan/plan.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_plan_fixture.dart';
import 'mcp_request_pg_fixture.dart';

export 'package:tentura_root/domain/plan/plan.dart';
export '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
export '../mcp/mcp_refusal_fixture.dart' show expectMcpRefusal;
export 'mcp_plan_fixture.dart';
export 'mcp_request_pg_fixture.dart' show expectApplied;

const saveTool = '${planTool}_save';
const restoreTool = '${planTool}_restore';
const doneTool = '${planTool}_step_done';
const cantTool = '${planTool}_step_cant_make';
const ackTool = '${planTool}_ack';
const planWrites = {
  'gql.BeaconPlanSave': saveTool,
  'gql.BeaconPlanRestore': restoreTool,
  'gql.BeaconPlanStepSetDone': doneTool,
  'gql.BeaconPlanStepCantMake': cantTool,
  'gql.BeaconPlanAck': ackTool,
};

JsonObject draft(int base, List<JsonObject> steps, {String? comment}) => {
  'base_revision_seq': base,
  'steps': steps,
  'comment': ?comment,
};

JsonObject restore(int base, {int from = 1}) => {
  'from_seq': from,
  'base_revision_seq': base,
};

Matcher outcome(int seq, [String kind = 'applied']) => allOf(
  containsPair('outcome', kind),
  containsPair('revisionSeq', seq),
);

extension PlanEditors on PlanRoom {
  Future<KnowledgeViewer> editor(String user, {bool allOutward = false}) async {
    final viewer = await KnowledgeViewer.create(
      api,
      user,
      scopes: ['tentura.read', 'requests.write'],
    );
    if (!allOutward) {
      await ConfirmationPgFixture(api.oauth).setMode(
        (id: viewer.grant, token: viewer.token),
        AgentConfirmMode.negativeOnly,
      );
    }
    return viewer;
  }

  Future<void> removeHelper() async {
    await getIt<CoordinationCase>().removeFromRoom(
      beaconId: id,
      offerUserId: helper,
      actorUserId: author,
      reason: 'The volunteer has left the team.',
    );
    expect(await offer.isAdmitted(), isFalse);
  }

  Future<void> seedStatus(BeaconStatus status, {String? target}) async {
    final row = await api.oauth.query(
      'UPDATE public.beacon SET status = @status WHERE id = @id RETURNING status',
      {'id': target ?? id, 'status': status.smallintValue},
    );
    expect(row.single.single, status.smallintValue);
  }

  JsonObject editA(String title, {int base = 1}) => draft(base, [
    {'id': a.id, 'title': title},
    {'id': b.id},
  ]);

  // All five operations have a real effect for the helper at revision two.
  JsonObject action(String tool) => switch (tool) {
    saveTool => editA('Arrange pickup', base: 2),
    restoreTool => restore(2),
    doneTool => {'step_id': a.id, 'done': true},
    cantTool => {'step_id': a.id, 'base_revision_seq': 2, 'option': 'chat'},
    ackTool => {'upto_seq': 2},
    _ => throw ArgumentError(tool),
  };
}

extension PlanWriter on KnowledgeViewer {
  Future<http.Response> attemptPlan(
    String tool,
    String request,
    String operation,
    JsonObject fields, {
    bool confirm = false,
  }) => call(tool, {
    'request_id': request,
    'operation_id': operation,
    ...fields,
    if (confirm) 'confirm': true,
  });

  Future<JsonObject> applyPlan(
    String tool,
    String request,
    String operation,
    JsonObject fields,
  ) async {
    final response = await attemptPlan(tool, request, operation, fields);
    return expectApplied(response)['structuredContent']! as JsonObject;
  }

  Future<http.Response> confirmedPlan(
    String tool,
    String request,
    String operation,
    JsonObject fields,
  ) async {
    expect(
      expectConfirmationRequired(
        await attemptPlan(tool, request, operation, fields),
      ),
      operation,
    );
    return attemptPlan(tool, request, operation, fields, confirm: true);
  }

  // Use the app's JWT mutation, not the agent surface, for competing edits.
  Future<void> appSave(
    String request,
    int base,
    List<PlanStepSnapshot> steps,
  ) async {
    final wire = await mcp.graphqlSuccess(jwt, '''
    mutation {
      beaconPlanSave(beaconId: "$request", baseRevisionSeq: $base,
        stepsJson: ${jsonEncode(PlanSnapshot(steps).encode())})
    }''', 'beaconPlanSave');
    expect(jsonDecode(wire! as String), outcome(base + 1));
  }

  Future<List<JsonObject>> appHistory(String request) async =>
      jsonRows((await appPlan(request, field: 'beaconPlanRevisions'))['items']);

  Future<List<JsonObject>> obligations(String request) async {
    final state = await read('tentura_request_state', {
      'request_id': request,
      'expand': ['obligations'],
    });
    return jsonRows((state['obligations']! as JsonObject)['items']);
  }

  // Snapshot the grant counter separately so a debit alone cannot masquerade
  // as a successful change to the Plan. usage() sums agent_budget_usage.units.
  Future<JsonObject> replaySnapshot() async => {
    'effects': await planEffects(),
    'units': await usage(),
  };

  // Include row contents: a coalesced tick, acknowledgement or replaced
  // delivery can change without increasing the number of rows.
  Future<JsonObject> planEffects() async => {
    for (final table in const [
      'beacon_plan',
      'beacon_plan_revision',
      'beacon_plan_member',
      'coordination_item',
      'beacon_room_message',
      'beacon_activity_event',
      'attention_occurrence',
      'attention_occurrence_recipient',
      'attention_channel_delivery',
      'inbox_item',
      'notification_outbox',
    ])
      table: await rows(table),
  };
}
