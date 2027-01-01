@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../attention/mcp_reconcile_fixture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../../../../client/test/support/forward_removal_contract.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart' show rowById;
import 'mcp_transport_fixture.dart';

/// App operations and screens for reconciling Activity, with the MCP tools
/// that give the same result.
const _surfaces = {
  'gql.AttentionClear': clear,
  'gql.AttentionClearSnapshot': snapshot,
  'gql.AttentionDismissAll': dismiss,
  'gql.AttentionMarkAllSeen': allSeen,
  'gql.AttentionMarkSeen': seen,
  'gql.AttentionMarkSeenForBeacon': requestSeen,
  'gql.AttentionMarkUnread': unread,
  'gql.AttentionMarkUnseen': unseen,
  'gql.AttentionReconcile': reconcile,
  'gql.AttentionSettle': settle,
  'gql.AttentionUndo': undo,
  'gql.BeaconUpdateSeenBy': updateReaders,
  'gql.DismissOfferAccepted': dismissAccepted,
  'gql.InboxItemStatusForBeacon': inbox,
  'gql.InboxSetStatus': setStatus,
  'gql.InboxTombstoneDismiss': tombstone,
  'gql.MarkBeaconPeopleSeen': peopleSeen,
  'gql.MarkBeaconUpdateSeen': updateSeen,
  'gql.OfferAcceptedDismissals': accepted,
  'screen.InboxRejectedScreen': inbox,
  'screen.InboxWatchingScreen': inbox,
};

const _suites = {
  'parity/t02_pg_test.dart',
  'attention/mcp_activity_convergence_pg_test.dart',
  'attention/mcp_attention_clear_pg_test.dart',
  'attention/mcp_attention_denials_pg_test.dart',
  'attention/mcp_attention_dismiss_pg_test.dart',
  'attention/mcp_attention_marks_pg_test.dart',
  'attention/mcp_attention_reconcile_pg_test.dart',
  'attention/mcp_attention_settle_pg_test.dart',
  'requests/mcp_inbox_status_pg_test.dart',
  'requests/mcp_inbox_tombstone_pg_test.dart',
  'requests/mcp_offer_accepted_dismissal_pg_test.dart',
};

const _limit = {'type': 'integer', 'minimum': 1, 'maximum': 100};
const _string = {'type': 'string'};

/// Inputs and output fields older clients use, recorded at commit 7a447d4bb.
/// Kept here, so regenerating the schema snapshot cannot hide a removal.
const _prior = {
  attentionTool: (
    inputs: {'limit': _limit, 'window_id': _string, 'cursor': _string},
    required: <String>[],
    outputs: ['window_id', 'upper', 'changes', 'outstanding'],
    item: <String>[],
  ),
  'tentura_attention_ack': (
    inputs: {
      'operation_id': _string,
      'window_id': _string,
      'receipt_ids': {'type': 'array', 'items': _string},
    },
    required: ['operation_id', 'window_id'],
    outputs: ['window_id'],
    item: <String>[],
  ),
  activityTool: (
    inputs: {
      'request_id': _string,
      'view': {
        'enum': ['log', 'receipts'],
      },
      'cursor': _string,
      'limit': _limit,
    },
    required: ['request_id'],
    outputs: ['items', 'nextCursor'],
    item: [
      'id',
      'type',
      'createdAt',
      'actorId',
      'target',
      'text',
      'obligation',
      'seenAt',
      'clearedAt',
      'settlementKind',
    ],
  ),
  workTool: (
    inputs: {
      'archived': {'type': 'boolean'},
      'cursor': _string,
      'limit': _limit,
    },
    required: <String>[],
    outputs: ['items', 'nextCursor'],
    item: [
      'id',
      'title',
      'status',
      'obligations',
      'unseenCount',
      'lastEvent',
    ],
  ),
  offersTool: (
    inputs: {'cursor': _string, 'limit': _limit},
    required: <String>[],
    outputs: ['items', 'nextCursor'],
    item: ['id', 'eventTotal', 'eventUnseenCount', 'eventsPreview'],
  ),
};

Future<void> main() async {
  test(
    'every app action that reconciles Activity is covered or explained',
    () async {
      final inventory = readInventory();
      final tools = actionDescriptors(inventory);
      final report = coverageArtifact('md');
      final rows = {
        for (final id in {
          ..._surfaces.keys,
          for (final row in inventoryRows(inventory))
            if (row['owner'] == 'T02') row['id']! as String,
        })
          id: rowById(inventory, id),
      };
      expect(
        [
          for (final MapEntry(:key, :value) in rows.entries)
            if (value['status'] == 'missing') key,
        ],
        isEmpty,
      );
      for (final MapEntry(key: id, value: row) in rows.entries) {
        final status = row['status']! as String;
        expect(
          report.split('\n'),
          contains(contains('`$id` $status')),
          reason: 'The report does not give $id as $status',
        );
        if (status == 'full') {
          expect(names(row, 'tools'), contains(_surfaces[id]), reason: id);
          for (final tool in names(row, 'tools')) {
            expect(tools, contains(tool));
            expect(
              row['authorization'],
              contains(names(tools[tool]!, 'scopes').first),
              reason: id,
            );
          }
          final path = row['testPath']! as String;
          expect(File('$repoRoot/$path').existsSync(), isTrue, reason: id);
          expect(
            [for (final suite in _suites) 'packages/server/test/agent/$suite'],
            contains(path),
            reason: '$id must cite a suite that performs the action',
          );
        } else {
          final reason = status == 'excluded'
              ? row['exclusion'] ?? row['exclusionReason']
              : row['partialReason'] ?? row['reviewedReason'] ?? row['reason'];
          expect(
            reason,
            isA<String>().having((s) => s.trim(), 'explanation', isNotEmpty),
            reason: id,
          );
        }
      }
      expect(
        report,
        contains(
          'scripts/run_tests.sh server-files test/agent/parity/t02_pg_test.dart',
        ),
      );
      await parity.expectCheckoutAudit();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('taking a forward out of Activity, «Not for me», Undo and returning it '
      'are inventoried with the tool that does the same', () {
    final inventory = readInventory();
    final tools = actionDescriptors(inventory);
    final rows = inventoryRows(inventory);
    for (final operation
        in RemovalWire.all.map((call) => call.operation).toSet()) {
      final row = rows.where(
        (row) =>
            row['surface'] == 'GraphQL' &&
            '${row['liveHandler']} ${row['outputSchema']}'.contains(
              RegExp('\\b$operation\\b'),
            ),
      );
      expect(row, isNotEmpty, reason: 'no inventory row for $operation');
      for (final each in row) {
        expect(each['status'], 'full', reason: operation);
        expect(
          names(each, 'tools'),
          contains(isIn({setStatus, ...removalWrites})),
          reason: operation,
        );
        expect(
          File('$repoRoot/${each['testPath']}').existsSync(),
          isTrue,
          reason: operation,
        );
      }
    }
    for (final tool in removalWrites) {
      expect(tools[tool]?['kind'], 'private', reason: tool);
      expect(
        rows.where((row) => names(row, 'tools').contains(tool)),
        isNotEmpty,
        reason: '$tool has no inventory row',
      );
    }
  });

  for (final (language, reading, window) in [
    (
      'en',
      r"(never|not|nothing|doesn't|don't)\b[^.]{0,80}\b(seen|read)\b",
      r'\b30[ -]seconds?\b',
    ),
    (
      'ru',
      r'(не|ничего|никогда)\s[^.]{0,80}(просмотрен|прочитан|увиден)',
      r'\b30 секунд',
    ),
  ]) {
    test(
      '$language guide names each reconciling tool, silent reading and the undo window',
      () {
        final guide = Directory('assets/agent_guide/$language')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .map((f) => f.readAsStringSync())
            .join('\n');
        for (final tool in activityActions) {
          expect(guide, matches(RegExp('\\b$tool\\b')));
        }
        // The wording is free, but it belongs beside the tools it explains.
        final explanation = guide
            .split(RegExp('^#{1,4} ', multiLine: true))
            .where((s) => activityActions.any(s.contains))
            .join('\n')
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase();
        expect(explanation, matches(RegExp(reading)));
        expect(explanation, matches(RegExp(window)));
      },
    );
  }

  await registerGrantTests('activity_actions', (fixture) {
    test('the removal tools are private writes an operation id can '
        'replay', () async {
      final api = fixture();
      final grant = await api.issue(scopes: authorizeScopes);
      final live = {
        for (final tool in listedMcpTools(
          await listMcpTools(api.probe, grant.access),
        ))
          tool['name']! as String: tool,
      };
      for (final tool in removalWrites) {
        expect(live, contains(tool));
        final hints = live[tool]!['annotations']! as JsonObject;
        expect(hints['readOnlyHint'], isFalse, reason: tool);
        expect(hints['openWorldHint'], isFalse, reason: tool);
        final input = live[tool]!['inputSchema']! as JsonObject;
        expect(input['additionalProperties'], isFalse, reason: tool);
        expect(input['required'], contains('operation_id'), reason: tool);
        expect(
          (input['properties']! as JsonObject).keys,
          everyElement(
            isIn([
              'operation_id',
              for (final each in RemovalTools.all)
                if (each.tool == tool) each.argument,
            ]),
          ),
          reason: '$tool takes no person and no earlier state',
        );
      }
      final output = live[setStatus]!['outputSchema']! as JsonObject;
      expect(output['properties'], contains(RemovalTools.decision));
    });

    test(
      'new actions are discoverable as private tools and older schemas keep their fields',
      () async {
        final api = fixture();
        final grant = await api.issue(scopes: authorizeScopes);
        final live = {
          for (final tool in listedMcpTools(
            await listMcpTools(api.probe, grant.access),
          ))
            tool['name']! as String: tool,
        };
        final documented = actionDescriptors(readInventory());
        for (final tool in activityActions) {
          expect(live, contains(tool));
          final writes = activityWrites.contains(tool);
          expect(live[tool]!['annotations'], {
            ...live[tool]!['annotations']! as JsonObject,
            'readOnlyHint': !writes,
            'openWorldHint': false,
          });
          final input = live[tool]!['inputSchema']! as JsonObject;
          expect(input['additionalProperties'], isFalse, reason: tool);
          expect(
            input['required'] ?? const <Object?>[],
            writes ? contains('operation_id') : isNot(contains('operation_id')),
            reason: tool,
          );
          expect(documented[tool]?['kind'], writes ? 'private' : 'read');
        }
        for (final MapEntry(key: name, value: prior) in _prior.entries) {
          final input = live[name]!['inputSchema']! as JsonObject;
          for (final MapEntry(:key, :value) in prior.inputs.entries) {
            expect(
              input['properties'],
              containsPair(key, {...value, 'description': isNotEmpty}),
              reason: name,
            );
          }
          expect(input['required'] ?? const [], prior.required, reason: name);
          final output = live[name]!['outputSchema']! as JsonObject;
          expect(output['required'], containsAll(prior.outputs), reason: name);
          if (prior.item.isEmpty) continue;
          if (output case {
            'properties': {
              'items': {
                'items': {'properties': final JsonObject fields},
              },
            },
          }) {
            expect(fields.keys, containsAll(prior.item), reason: name);
          } else {
            fail('$name no longer describes its items');
          }
        }
      },
    );
  });
}
