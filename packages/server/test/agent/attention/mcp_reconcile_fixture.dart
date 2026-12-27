import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../../client/test/support/forward_removal_contract.dart';
import '../../support/isolated_hasura_session.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_knowledge_pg_fixture.dart' show refusal;
import '../requests/mcp_activity_fixture.dart';

export 'package:tentura_server/utils/id.dart' show generateId;
export '../mcp/mcp_knowledge_pg_fixture.dart' show startKnowledgeHasura;
export '../requests/mcp_activity_fixture.dart';

// Keep the proposed wire spelling together; app field names on the way out,
// snake case on the way in, as for request_activity.
const seen = 'tentura_attention_mark_seen';
const unseen = 'tentura_attention_mark_unseen';
const unread = 'tentura_attention_mark_unread';
const requestSeen = 'tentura_attention_mark_request_seen';
const allSeen = 'tentura_attention_mark_all_seen';
const updateSeen = 'tentura_request_update_seen';
const updateReaders = 'tentura_request_update_seen_by';
const peopleSeen = 'tentura_request_people_seen';
const settle = 'tentura_attention_settle';
const snapshot = 'tentura_attention_clear_snapshot';
const clear = 'tentura_attention_clear';
const dismiss = 'tentura_attention_dismiss_all';
const undo = 'tentura_attention_undo';
const reconcile = 'tentura_attention_reconcile';
const inbox = 'tentura_inbox';
const setStatus = 'tentura_inbox_set_status';
const tombstone = 'tentura_inbox_tombstone_dismiss';
const accepted = 'tentura_offer_accepted_dismissals';
const dismissAccepted = 'tentura_offer_accepted_dismiss';

/// The guarded removal beside [setStatus].
final removalWrites = {for (final each in RemovalTools.all) each.tool};

const activityWrites = [
  seen,
  unseen,
  unread,
  requestSeen,
  allSeen,
  updateSeen,
  peopleSeen,
  settle,
  clear,
  dismiss,
  undo,
  reconcile,
  setStatus,
  tombstone,
  dismissAccepted,
];
const activityActions = [
  ...activityWrites,
  updateReaders,
  snapshot,
  inbox,
  accepted,
];

/// Inbox statuses by their stored number: the app reads the column through
/// Hasura as an int (client `InboxItemStatus`), MCP spells the same status out.
const statuses = [
  'needsMe',
  'watching',
  'rejected',
  'closedBeforeResponse',
  'deletedBeforeResponse',
];

/// The app reads and writes the inbox only through Hasura, so these suites are
/// no evidence without it: a local run throws instead of skipping quietly, so
/// the parity entrypoint cannot be green. Docker-less CI prints each of the
/// [tests] that did not run.
Future<String?> inboxEvidenceSkipReason(List<String> tests) =>
    IsolatedHasuraSession.evidenceSkipReason(tests.join('; '));

Future<KnowledgeViewer> actor(McpPgFixture api, String id) =>
    KnowledgeViewer.create(api, id, scopes: authorizeScopes);

JsonObject request(String id) => {'request_id': id};
JsonObject receiptIds(String id) => {
  'ids': [id],
};
JsonObject changeStatus(String id, String status) => {
  ...request(id),
  'status': status,
};
JsonObject undoArgs(JsonObject result) => {
  'target_operation_id': result['operationId'],
  'undo_token': result['undoToken'],
};
JsonObject clearArgs(JsonObject capture) => {
  'snapshot_token': capture['snapshotToken'],
};

// Invalid params is also used to mask inaccessible objects. Require a live
// positive control in tests using this matcher, not just a missing method.
JsonObject denial(http.Response reply) {
  final body = jsonDecode(reply.body) as JsonObject;
  if (body.containsKey('error')) return invalidParams(reply);
  return refusal(reply);
}

extension ActivitySession on KnowledgeViewer {
  Future<JsonObject> apply(String tool, [JsonObject args = const {}]) =>
      read(tool, {'operation_id': generateId('O'), ...args});
  Future<JsonObject> refused(String tool, JsonObject args) async =>
      denial(await call(tool, {'operation_id': generateId('O'), ...args}));
  Future<Object?> mutate(String field, String selection) =>
      mcp.graphqlSuccess(jwt, 'mutation { $selection }', field);
  Future<JsonObject> receipt(String room, String key) async => items(
    await read(activityTool, {...request(room), 'view': 'receipts'}),
  ).singleWhere((r) => r['id'] == key);
  Future<String> event(String room, String key) async =>
      (await appHistoryFor(
            room,
          )).singleWhere((r) => r['presentationKey'] == key)['id']!
          as String;
  Future<Iterable<Object?>> outstanding(String room) async => jsonRows(
    (await read(attentionTool))['outstanding'],
  ).where((r) => r['requestId'] == room).map((r) => r['kind']);
  Future<JsonObject> capture(String room, {String? only}) => read(
    snapshot,
    only == null
        ? {...request(room), 'kind': 'request_open'}
        : {'receipt_id': only, 'kind': 'explicit'},
  );
  Future<JsonObject> appCapture(String room, {String? only}) async =>
      (await graph(
            'attentionClearSnapshot',
            'attentionClearSnapshot(${only == null ? 'kind:"request_open", beaconId:"$room"' : 'kind:"explicit", receiptId:"$only"'}) { snapshotToken receiptIds }',
          ))!
          as JsonObject;
  Future<JsonObject> appClear(JsonObject token) async =>
      (await mutate(
            'attentionClear',
            'attentionClear(operationId:"${generateId('O')}", snapshotToken:"${token['snapshotToken']}") { operationId appliedReceiptIds status undoToken }',
          ))!
          as JsonObject;
  Future<JsonObject> inboxRow(String room) async => read(inbox, request(room));
  Future<List<JsonObject>> stored(
    String table,
    String where,
    JsonObject args,
  ) async => [
    for (final row in await mcp.oauth.query(
      'SELECT * FROM public.$table WHERE $where ORDER BY 1',
      args,
    ))
      row.toColumnMap(),
  ];

  /// The app's whole receipt history of [room], across all its pages.
  Future<List<JsonObject>> allHistory(String room) async {
    final all = <JsonObject>[];
    Object? cursor;
    do {
      final page =
          (await graph('attentionRequestHistory', '''
attentionRequestHistory(beaconId:"$room", limit:100${cursor == null ? '' : ', cursor:"$cursor"'}) {
        items { id seenAt clearedAt settledAt settlementKind requiresAction presentationKey }
        nextCursor
      }'''))!
              as JsonObject;
      all.addAll(items(page));
      cursor = page['nextCursor'];
    } while (cursor != null);
    return all;
  }

  Future<List<Object?>> clearedIds(String room) async => [
    for (final row in await allHistory(room))
      if (row['clearedAt'] != null) row['id'],
  ];

  // A real forwarded Request. The forward trigger supplies the inbox row;
  // update the Request, not the protected terminal status on that row.
  Future<FactRoom> forwarded({int status = 0}) async {
    final room = await FactRoom.create(mcp);
    await room.invite(user: id, member: false);
    final args = {'u': id, 'b': room.id, 's': status};
    if (status == 1 || status == 2) {
      await mcp.oauth.query(
        'UPDATE public.inbox_item SET status=@s WHERE user_id=@u AND beacon_id=@b',
        args,
      );
    } else if (status >= 3) {
      await mcp.oauth.query('UPDATE public.beacon SET status=@s WHERE id=@b', {
        's': status == 3 ? 6 : 2,
        'b': room.id,
      });
    }
    final row = await stored('inbox_item', 'user_id=@u AND beacon_id=@b', {
      'u': id,
      'b': room.id,
    });
    expect(row.single['status'], status);
    return room;
  }

  // Same optional receipt shape as attention_dismiss_sweep_pg_test. Seed a
  // whole page in one statement so a bounded sweep really has to continue.
  Future<List<String>> infos(
    String room, {
    int count = 1,
    bool read = false,
    bool cleared = false,
  }) async {
    final prefix = generateId('N');
    final rows = await mcp.oauth.query(
      '''
INSERT INTO public.notification_outbox
(id,account_id,category,kind,priority,title,body,action_url,dedup_key,beacon_id,
 source_event_key,destination_kind,presentation_key,presentation_payload,
 suppression_class,access_policy,requires_action,seen_at,cleared_at,clear_reason)
SELECT @p || i,@u,'coordination','coordinationChanged','normal','Title','Body',
 '/attention',@p || i,@b,@p || i,'beacon','request_status_changed',
 '{"eventType":"requestStatusChanged"}'::jsonb,'standard','beacon_content',false,
 CASE WHEN @read THEN now() END,CASE WHEN @cleared THEN now() END,
 CASE WHEN @cleared THEN 'explicit' END
FROM generate_series(1,@n::int) i RETURNING id
''',
      {
        'p': prefix,
        'u': id,
        'b': room,
        'read': read,
        'cleared': cleared,
        'n': count,
      },
    );
    return [for (final row in rows) row.single! as String];
  }

  Future<String> info(
    String room, {
    bool read = false,
    bool cleared = false,
  }) async => (await infos(room, read: read, cleared: cleared)).single;
}

// Storage the app already uses, touched only to arrange what no command can
// (lost rows, elapsed time) or to prove that nothing at all was written.
// Outcomes a caller can see are asserted through the app or MCP instead.

Future<void> loseReceipt(McpPgFixture api, String id) => api.oauth.query(
  'DELETE FROM public.notification_outbox WHERE id=@id',
  {'id': id},
);

Future<void> expireUndo(McpPgFixture api, Object? operation) async {
  final moved = await api.oauth.query(
    "UPDATE public.attention_clear_operation SET undo_deadline=now()-interval '1 second' WHERE id=@op RETURNING id",
    {'op': operation},
  );
  expect(moved, hasLength(1));
}

Future<String> authorOf(McpPgFixture api, String room) async =>
    (await api.oauth.query('SELECT user_id FROM public.beacon WHERE id=@b', {
          'b': room,
        })).single.single!
        as String;

/// A receipt its owner may no longer read, so no read can show it unchanged.
Future<JsonObject> storedReceipt(McpPgFixture api, String id) async =>
    (await api.oauth.query(
      'SELECT * FROM public.notification_outbox WHERE id=@id',
      {'id': id},
    )).single.toColumnMap();

/// Everything the reconciling commands may write.
Future<JsonObject> storedState(KnowledgeViewer v) async => {
  for (final table in [
    'notification_outbox',
    'inbox_item',
    'beacon_update_seen',
    'beacon_people_seen',
    'offer_accepted_dismissal',
    'beacon_help_offer',
  ])
    table: await v.rows(table),
};

/// Puts the row a command changed back behind the server's back, so that a
/// retry which runs the command again, even idempotently, is observable.
Future<void> rewind(ActivityTarget t, String tool) async {
  const cleared =
      "cleared_at=now(), clear_reason='explicit', cleared_by_operation_id=NULL";
  const active =
      'cleared_at=NULL, clear_reason=NULL, cleared_by_operation_id=NULL';
  final sql = switch (tool) {
    seen || requestSeen || allSeen || clear || dismiss =>
      'UPDATE public.notification_outbox SET seen_at=NULL, $active '
          'WHERE account_id=@user AND beacon_id=@room',
    unseen =>
      'UPDATE public.notification_outbox SET seen_at=now() '
          'WHERE account_id=@user AND beacon_id=@room',
    unread || undo =>
      'UPDATE public.notification_outbox SET seen_at=now(), $cleared '
          'WHERE account_id=@user AND beacon_id=@room',
    settle =>
      'UPDATE public.notification_outbox SET settled_at=NULL, '
          'settlement_kind=NULL, settled_by_user_id=NULL, '
          'settled_by_occurrence_id=NULL '
          'WHERE account_id=@user AND beacon_id=@room',
    reconcile =>
      'DELETE FROM public.notification_outbox '
          "WHERE account_id=@user AND beacon_id=@room AND presentation_key='help_offer_submitted'",
    setStatus =>
      'UPDATE public.inbox_item SET status=0 WHERE user_id=@user AND beacon_id=@room',
    tombstone =>
      'UPDATE public.inbox_item SET tombstone_dismissed_at=NULL '
          'WHERE user_id=@user AND beacon_id=@room',
    updateSeen || peopleSeen || dismissAccepted =>
      'DELETE FROM public.${switch (tool) {
        updateSeen => 'beacon_update_seen',
        peopleSeen => 'beacon_people_seen',
        _ => 'offer_accepted_dismissal',
      }} WHERE user_id=@user AND beacon_id=@room',
    _ => fail('No stored effect for $tool'),
  };
  await t.viewer.mcp.oauth.query(sql, {'user': t.viewer.id, 'room': t.room});
}

/// Promotes a room member the way the author does in the app.
Future<void> promoteSteward(
  McpPgFixture api,
  FactRoom room,
  String user,
) async => api.expectMutationSuccess(
  await api.humanJwt(user: room.author),
  'mutation { BeaconStewardPromote(beaconId:"${room.id}",stewardUserId:"$user") }',
  'BeaconStewardPromote',
);

typedef InboxGraph =
    Future<JsonObject> Function(
      KnowledgeViewer,
      String, {
      JsonObject variables,
    });
Future<List<JsonObject>> appInbox(
  InboxGraph graph,
  KnowledgeViewer viewer, {
  String? room,
}) async => jsonRows(
  (await graph(viewer, '''
{
  inbox_item${room == null ? '' : '(where:{beacon_id:{_eq:"$room"}})'} {
    beacon_id status rejection_message private_note tombstone_dismissed_at
  }
}'''))['inbox_item'],
);
Future<List<Object?>> appDismissals(KnowledgeViewer viewer) async =>
    ((await viewer.graph(
              'offerAcceptedDismissals',
              'offerAcceptedDismissals { beaconIds }',
            ))!
            as JsonObject)['beaconIds']!
        as List;

/// One actionable target per command. Use the app to create prerequisites,
/// so a missing sibling MCP tool cannot mask the action under test.
final class ActivityTarget {
  ActivityTarget(this.viewer, this.room, this.args, [this.receipt]);
  final KnowledgeViewer viewer;
  final String room;
  final JsonObject args;
  final String? receipt;

  static Future<ActivityTarget> create(McpPgFixture api, String tool) async {
    if (tool == settle || tool == dismissAccepted || tool == reconcile) {
      final offer = await AdmissionOffer.create(
        api,
        admitted: tool == dismissAccepted,
      );
      final v = await actor(
        api,
        tool == dismissAccepted ? offer.helper : offer.author,
      );
      if (tool == dismissAccepted) {
        return ActivityTarget(v, offer.id, request(offer.id));
      }
      final live = await v.event(offer.id, 'help_offer_submitted');
      if (tool == reconcile) {
        await loseReceipt(api, live);
        return ActivityTarget(v, offer.id, {});
      }
      return ActivityTarget(v, offer.id, {
        'receipt_id': live,
        'kind': 'dismissed',
      }, live);
    }
    final base = await FactRoom.create(api);
    final v = await actor(api, base.author);
    if (tool == updateSeen || tool == peopleSeen) {
      await v.mutate(
        'BeaconRoomNowLineUpdate',
        'BeaconRoomNowLineUpdate(beaconId:"${base.id}",text:"New meeting",baseRevision:0){ updatedBy }',
      );
      return ActivityTarget(v, base.id, request(base.id));
    }
    final room = (await v.forwarded(status: tool == tombstone ? 3 : 0)).id;
    if (tool == tombstone) return ActivityTarget(v, room, request(room));
    if (tool == setStatus) {
      return ActivityTarget(v, room, changeStatus(room, 'watching'));
    }
    final id = await v.info(
      room,
      read: tool == unread || tool == unseen,
      cleared: tool == unread,
    );
    final args = switch (tool) {
      seen || unread || unseen => receiptIds(id),
      requestSeen => request(room),
      allSeen => <String, Object?>{'surface': 'activity'},
      clear => clearArgs(await v.appCapture(room)),
      dismiss => <String, Object?>{'include_outcomes': true},
      undo => undoArgs(await v.appClear(await v.appCapture(room))),
      _ => fail('No target for $tool'),
    };
    return ActivityTarget(v, room, args, id);
  }
}
