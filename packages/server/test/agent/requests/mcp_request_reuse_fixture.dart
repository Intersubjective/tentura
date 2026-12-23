import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/plan/plan.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';

import 'mcp_child_fixture.dart';

export 'package:tentura_root/domain/plan/plan.dart'
    show PlanStepSnapshot, newPlanStepId;
export 'mcp_child_fixture.dart';
export 'mcp_fact_snapshot_fixture.dart';

const reuseTool = 'tentura_request_reuse';
const promotionSourceTool = 'tentura_request_promotion_source';

JsonObject reuseInput(
  String source, {
  String operation = 'reuse-request',
  JsonObject extra = const {},
}) => {'operation_id': operation, 'source_request_id': source, ...extra};

/// Everything reusing a Request or growing one could write.
Future<JsonObject> workEffects(Lifecycle f) async => {
  ...await childEffects(f),
  for (final table in [
    'beacon_author_invite',
    'beacon_child_commands',
    'beacon_plan',
    'beacon_plan_revision',
    'coordination_item',
    'vote_user',
  ])
    table: await f.author.rows(table),
};

/// Rows that belong to one Request, by table, as complete JSON.
Future<Map<String, List<Object?>>> requestRows(Lifecycle f, String id) async =>
    {
      for (final table in [
        'beacon',
        'beacon_room_message',
        'beacon_participant',
        'beacon_help_offer',
        'beacon_forward_edge',
        'beacon_author_invite',
        'beacon_image',
        'beacon_plan',
        'coordination_item',
        'inbox_item',
      ])
        table: [
          for (final row in await f.api.oauth.query(
            'SELECT to_jsonb(t)::text FROM public.$table t '
            'WHERE ${table == 'beacon' ? 'id' : 'beacon_id'} = @id ORDER BY 1',
            {'id': id},
          ))
            row.single,
        ],
    };

/// The author saves the first revision of a Request's Plan in the app.
Future<void> saveAppPlan(
  String request,
  String author,
  List<PlanStepSnapshot> steps,
) async {
  final saved = await getIt<BeaconPlanCase>().save(
    actorId: author,
    beaconId: request,
    baseSeq: 0,
    stepsJson: PlanSnapshot(steps).encode(),
  );
  expect(saved.revisionSeq, 1);
}

extension ReuseViewer on KnowledgeViewer {
  /// Reuses [source] and returns the new draft's id with the Facts it took.
  Future<({String id, List<Object?> facts})> reuse(
    String source, {
    String operation = 'reuse-request',
    JsonObject extra = const {},
  }) async {
    final result = expectApplied(
      await call(
        reuseTool,
        reuseInput(source, operation: operation, extra: extra),
      ),
    );
    final data = result['structuredContent']! as JsonObject;
    expect(data.keys, unorderedEquals(['request_id', 'copied_fact_ids']));
    final id = data['request_id'];
    expect(id, allOf(isA<String>(), isNotEmpty, isNot(source)));
    return (
      id: id! as String,
      facts: data['copied_fact_ids']! as List<Object?>,
    );
  }

  Future<List<JsonObject>> appSteps(String request) async => jsonRows(
    (jsonDecode(
          (await graph('beaconPlan', 'beaconPlan(beaconId: "$request")'))!
              as String,
        )
        as JsonObject)['steps'],
  );
}
