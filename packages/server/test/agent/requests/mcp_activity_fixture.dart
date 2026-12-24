import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';

import 'mcp_admission_pg_fixture.dart';
import 'mcp_plan_fixture.dart';

export 'mcp_admission_pg_fixture.dart' show AdmissionOffer;
export 'mcp_fact_fixture.dart' show FactRoom;
export 'mcp_plan_fixture.dart';

const activityTool = 'tentura_request_activity';
const workTool = 'tentura_my_work';
const offersTool = 'tentura_activity_offers';
const stateTool = 'tentura_request_state';
const attentionTool = 'tentura_attention';

JsonObject destination(String request, String kind, String id) => {
  'kind': kind,
  'id': id,
  'requestId': request,
};

/// The app receipt fields that decide where a tap on the row leads.
const receiptFields =
    'beaconId coordinationItemId targetEntityId presentationPayloadJson';

String receiptKind(JsonObject receipt) =>
    (jsonDecode(receipt['presentationPayloadJson']! as String)
            as JsonObject)['eventType']!
        as String;

/// The same object the app opens for its [receipt], taken from that receipt.
JsonObject receiptTarget(JsonObject receipt) {
  final (kind, id) = switch (receiptKind(receipt)) {
    'planStepDue' || 'planStepTurn' => (
      'planStep',
      receipt['coordinationItemId'],
    ),
    'planChangePending' || 'planEdited' => ('plan', receipt['beaconId']),
    'helpOfferSubmitted' => ('participant', receipt['targetEntityId']),
    'requestStatusChanged' => ('request', receipt['beaconId']),
    final other => fail('No known destination for $other: $receipt'),
  };
  return destination(receipt['beaconId']! as String, kind, id! as String);
}

Future<KnowledgeViewer> reader(
  McpPgFixture api,
  String user, {
  bool discussion = false,
}) => KnowledgeViewer.create(
  api,
  user,
  scopes: [
    'tentura.read',
    if (discussion) 'discussions.read',
  ],
);

Future<void> accept(AdmissionOffer offer) =>
    getIt<CoordinationCase>().acceptHelpOffer(
      beaconId: offer.id,
      offerUserId: offer.helper,
      actorUserId: offer.author,
    );

Future<void> share(String author, String id, String recipient) async {
  await getIt<ForwardCase>().forward(
    senderId: author,
    beaconId: id,
    recipientIds: [recipient],
  );
}

// Move real receipts behind the MCP change window's transaction safety lag.
// Keep their order, presentation data and settlement state intact.
Future<void> ageEvents(McpPgFixture api, String request) async {
  for (final table in ['notification_outbox', 'beacon_activity_event']) {
    await api.oauth.query(
      "UPDATE public.$table SET created_at=created_at-interval '1 minute' WHERE beacon_id=@id",
      {'id': request},
    );
  }
}

List<JsonObject> items(JsonObject page) => jsonRows(page['items']);
Iterable<Object?> ids(JsonObject page) => items(page).map((row) => row['id']);

JsonObject invalidParams(http.Response response) {
  final error = (jsonDecode(response.body) as JsonObject)['error'];
  expect(error, {
    'code': -32602,
    'message': 'Invalid params',
  }, reason: response.body);
  return error! as JsonObject;
}

extension ActivityReads on KnowledgeViewer {
  Future<JsonObject> section(
    String request,
    String name, {
    int? limit,
    String? cursor,
  }) async =>
      (await read(stateTool, {
            'request_id': request,
            'expand': [name],
            '${name}_limit': ?limit,
            '${name}_cursor': ?cursor,
          }))[name]!
          as JsonObject;

  Future<List<JsonObject>> appEvents(String request) async => jsonRows(
    await graph('BeaconActivityEventList', '''
      BeaconActivityEventList(beaconId: "$request") {
        id visibility type actorId createdAt
      }
    '''),
  );

  Future<List<JsonObject>> appHistoryFor(String request) async => items(
    (await graph('attentionRequestHistory', '''
      attentionRequestHistory(beaconId: "$request") {
        items { id seenAt clearedAt settledAt settlementKind requiresAction presentationKey }
      }
    '''))!
        as JsonObject,
  );
}
