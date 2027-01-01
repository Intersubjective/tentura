@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_activity_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart';
import 'mcp_tool_evidence_fixture.dart';
import 'mcp_transport_fixture.dart';

const _reads = [activityTool, workTool, offersTool];
const _surfaces = [
  'gql.ActivityAttention',
  'gql.ActivityOffers',
  'gql.ActivityOffersCount',
  'gql.ActivityOffersHydrate',
  'gql.ActivityOffersV2',
  'gql.AttentionClearSnapshot',
  'gql.AttentionFeed',
  'gql.AttentionLiveObligations',
  'gql.AttentionMarkers',
  'gql.AttentionRequestHistory',
  'gql.AttentionSurfaceSummary',
  'gql.BeaconActivityEventList',
  'gql.InboxFetch',
  'gql.InboxItemStatusForBeacon',
  'gql.InboxRoomContextBatch',
  'gql.MyWorkArchived',
  'gql.MyWorkAttention',
  'gql.MyWorkInit',
  'gql.MyWorkLastActivityEvent',
  'gql.UserSubscribe',
  'screen.HomeScreen',
  'screen.InboxRejectedScreen',
  'screen.InboxScreen',
  'screen.InboxWatchingScreen',
  'screen.MyWorkScreen',
  'screen.UpdatesScreen',
];

const _suites = {
  'parity/t01_pg_test.dart',
  'attention/agent_attention_outstanding_pg_test.dart',
  'attention/agent_attention_targets_pg_test.dart',
  'attention/mcp_activity_invalidation_pg_test.dart',
  'attention/mcp_activity_offers_pg_test.dart',
  'mcp/mcp_activity_state_pg_test.dart',
  'mcp/mcp_plan_obligations_pg_test.dart',
  'mcp/mcp_request_state_pg_test.dart',
  'requests/mcp_activity_access_loss_pg_test.dart',
  'requests/mcp_activity_paging_pg_test.dart',
  'requests/mcp_my_work_pg_test.dart',
  'requests/mcp_request_activity_pg_test.dart',
  'requests/mcp_request_activity_receipts_pg_test.dart',
};

/// The suite behind a covered row must exercise what the row claims: one of
/// the Activity suites above, or a suite that names or calls a tool of the row.
bool _provesRow(String path, List<String> tools) {
  if (_suites.any((suite) => path == 'packages/server/test/agent/$suite')) {
    return true;
  }
  final suite = File('$repoRoot/$path');
  // Inventory suites name every tool, so a mention there proves nothing.
  if (path.endsWith('_inventory_test.dart')) return false;
  final source = suite.readAsStringSync();
  return tools.any(
    (tool) =>
        source.contains("'$tool'") || suiteCalls(suite, tool, constant: tool),
  );
}

/// Schemas and responses of the three extended reads as recorded at commit
/// 82a78a832, before Activity targets. Kept here, not read from the refreshable
/// snapshot, so that regenerating the snapshot cannot hide a removed field.
final _priorSchemas = {
  attentionTool: (
    inputs: {
      'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
      'window_id': {'type': 'string'},
      'cursor': {'type': 'string'},
    },
    required: <String>[],
    outputs: ['window_id', 'upper', 'changes', 'outstanding'],
  ),
  overviewTool: (
    inputs: <String, Object?>{},
    required: <String>[],
    outputs: [
      'profile',
      'counts',
      'effectiveCaps',
      'remainingCapacity',
      'tagCount',
      'openObligationsCount',
    ],
  ),
  stateTool: (
    inputs: {
      'request_id': {'type': 'string'},
      for (final section in [
        'media',
        'obligations',
        'links',
      ]) ...{
        '${section}_cursor': {'type': 'string'},
        '${section}_limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
      },
    },
    required: ['request_id'],
    outputs: ['id', 'status', 'relation'],
  ),
};

/// [actual] still has every field of [recorded] with its value; additions pass.
void _expectKept(Object? actual, JsonObject recorded) {
  for (final MapEntry(:key, :value) in recorded.entries) {
    expect(actual, containsPair(key, value));
  }
}

/// [rows] by kind, each with exactly the [recorded] navigation fields. A field
/// recorded as null was absent then and must not appear with a value now.
void _expectRows(Object? rows, Map<String, JsonObject> recorded) {
  final byKind = {for (final row in jsonRows(rows)) row['kind']: row};
  expect(byKind.keys, unorderedEquals(recorded.keys));
  for (final MapEntry(key: kind, value: fields) in recorded.entries) {
    final row = byKind[kind]!;
    expect(row['id'], isA<String>());
    expect(DateTime.parse(row['created_at']! as String).isUtc, isTrue);
    expect(
      {
        for (final key in ['requestId', 'userId', 'targetId', 'surface'])
          key: row[key],
      },
      fields,
      reason: kind,
    );
  }
}

Future<void> main() async {
  test(
    'each Activity surface has tested coverage, an explanation or a new owner',
    () async {
      final inventory = readInventory();
      final report = coverageArtifact('md');
      final tools = actionDescriptors(inventory);
      for (final name in _reads) {
        expect(tools, contains(name));
        expect(
          tools[name],
          containsPair('scopes', ['tentura.read']),
          reason: name,
        );
        expect(report, contains(name));
      }
      for (final id in {
        ..._surfaces,
        for (final row in inventoryRows(inventory))
          if (row['owner'] == 'T01') row['id']! as String,
      }) {
        final row = rowById(inventory, id);
        final status = row['status'];
        expect(
          report.split('\n'),
          contains(allOf(contains(id), contains(status))),
          reason: 'The report does not give $id as $status',
        );
        if (id == 'gql.AttentionClearSnapshot') expect(row['owner'], 'T02');
        if (status == 'missing') {
          expect(
            row['owner'],
            allOf(isA<String>(), isNotEmpty, isNot('T01')),
            reason: id,
          );
        } else if (status == 'full') {
          expect(names(row, 'tools'), isNotEmpty, reason: id);
          for (final tool in names(row, 'tools')) {
            expect(tools, contains(tool));
            expect(
              row['authorization'],
              contains(names(tools[tool]!, 'scopes').first),
            );
          }
          expect(row['testPath'], endsWith('_test.dart'));
          final path = row['testPath']! as String;
          expect(File('$repoRoot/$path').existsSync(), isTrue, reason: id);
          expect(
            _provesRow(path, names(row, 'tools')),
            isTrue,
            reason: '$path does not exercise ${row['tools']} for $id',
          );
        } else {
          expect(status, isIn(['partial', 'excluded']));
          final reason = status == 'excluded'
              ? row['exclusionReason']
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
          'scripts/run_tests.sh server-files test/agent/parity/t01_pg_test.dart',
        ),
      );
      await parity.expectCheckoutAudit();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  for (final (language, destination, obligation, information) in [
    ('en', 'target', 'obligation', 'inform|notice'),
    (
      'ru',
      'target|цел[ьиея]|переход|перейти',
      'obligation|обяза',
      'информ|сведен|уведом',
    ),
  ]) {
    test(
      '$language guide explains targets, live obligations and informational updates',
      () {
        final guide = Directory('assets/agent_guide/$language')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .map((f) => f.readAsStringSync())
            .join('\n');
        for (final term in [
          ..._reads,
          stateTool,
          attentionTool,
          'activity',
          'obligations',
          'links',
          'receipts',
        ]) {
          expect(guide, matches(RegExp('\\b$term\\b')));
        }
        // The words are free; the section on the new reads must explain them.
        final explanation = guide
            .split(RegExp('^#{1,4} ', multiLine: true))
            .where((s) => _reads.any(s.contains))
            .join('\n')
            .toLowerCase();
        for (final idea in [destination, obligation, information]) {
          expect(explanation, matches(RegExp(idea)));
        }
      },
    );
  }

  await McpPgFixture.register('activity_tools', (fixture) {
    test(
      'only the read grant discovers the three read-only Activity tools',
      () async {
        final api = fixture();
        for (final scope in authorizeScopes) {
          await api.oauth.reset();
          final token = (await api.issue(scopes: [scope])).access;
          final tools = listedMcpTools(await listMcpTools(api.probe, token));
          final reads = tools.where((tool) => _reads.contains(tool['name']));
          expect(
            reads.map((t) => t['name']),
            scope == 'tentura.read' ? unorderedEquals(_reads) : isEmpty,
            reason: scope,
          );
          for (final read in reads) {
            expect(read['annotations'], containsPair('readOnlyHint', true));
          }
        }
      },
    );

    test(
      'discovery matches frozen Activity schemas and replays legacy calls unchanged',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as JsonObject;
        final recorded = snapshot['tools']! as JsonObject;
        expect(
          recorded.keys,
          containsAll([..._reads, stateTool, attentionTool, overviewTool]),
        );
        final api = fixture();
        final grant = await api.issue(scopes: authorizeScopes);
        final live = listedMcpTools(
          await listMcpTools(
            api.probe,
            grant.access,
            revision: snapshot['revision']! as String,
          ),
        );
        expect(live.map((t) => t['name']), unorderedEquals(recorded.keys));
        for (final tool in live) {
          final name = tool['name']! as String;
          final entry = recorded[name]! as JsonObject;
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(tool[key], entry[key], reason: '$name $key');
          }
          expect(entry['legacyCalls'], isNotEmpty, reason: name);
        }
        for (final (name, calls) in [
          (
            attentionTool,
            [
              {'limit': 5},
            ],
          ),
          (overviewTool, [<String, Object?>{}]),
          (
            stateTool,
            [
              {'request_id': legacyCallRequest},
              {
                'request_id': legacyCallRequest,
                'expand': ['timing', 'permissions', 'links'],
                'links_limit': 1,
              },
            ],
          ),
        ]) {
          expect(
            (recorded[name]! as JsonObject)['legacyCalls'],
            containsAll(calls),
          );
        }
        for (final MapEntry(key: name, value: prior) in _priorSchemas.entries) {
          final tool = live.singleWhere((t) => t['name'] == name);
          final input = tool['inputSchema']! as JsonObject;
          _expectKept(input['properties'], {
            for (final MapEntry(:key, :value) in prior.inputs.entries)
              key: {...value! as JsonObject, 'description': isNotEmpty},
          });
          if (name == stateTool) {
            for (final field in ['requirements_cursor', 'requirements_limit']) {
              expect(input['properties'], isNot(contains(field)));
            }
          }
          expect(input['required'] ?? const [], prior.required, reason: name);
          expect(
            (tool['outputSchema']! as JsonObject)['required'],
            containsAll(prior.outputs),
            reason: name,
          );
        }
        await api.oauth.reset();
        await parity.expectLegacyCalls(api);
      },
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }, beforeStart: parity.installLegacyCallStorage);

  await registerGrantTests('activity_compat', (fixture) {
    test(
      'calls recorded before Activity targets still return their fields and values',
      () async {
        final room = await PlanRoom.create(fixture());
        final late = await room.offer.volunteer('Late volunteer');
        await ageEvents(room.api, room.id);
        JsonObject row(String? user, [String? target]) => {
          'requestId': room.id,
          'userId': user,
          'targetId': target,
          'surface': 'myWork',
        };
        for (final (user, name, people, relation, permissions, live, past) in [
          (
            room.author,
            'Another organizer',
            3,
            {
              'accessLevel': 'author',
              'accessReasons': ['author'],
            },
            ['edit', 'close', 'forward'],
            {'helpOfferSubmitted': row(late, late)},
            <String, JsonObject>{},
          ),
          (
            room.helper,
            'Volunteer',
            2,
            {
              'accessLevel': 'member',
              'accessReasons': ['admitted', 'forwarded', 'applied'],
            },
            ['forward'],
            {
              'planChangePending': row(room.author, room.id),
              'planStepDue': row(null, room.id),
            },
            {'offerAccepted': row(room.author)},
          ),
        ]) {
          final viewer = await KnowledgeViewer.create(
            room.api,
            user,
            scopes: authorizeScopes,
          );
          final attention = await viewer.read(attentionTool, {'limit': 5});
          _expectKept(attention, {'next_cursor': null});
          expect(attention['window_id'], isA<String>());
          expect(attention['upper'], isA<String>());
          _expectRows(attention['outstanding'], live);
          if (past.isNotEmpty) {
            _expectRows(attention['changes'], {...live, ...past});
          }
          _expectKept(await viewer.read(overviewTool), {
            'profile': {
              'id': user,
              'displayName': readText(name, by: 'self', author: name),
            },
            'counts': {'people': people, 'phantoms': 0},
            'effectiveCaps': {
              'activePhantomCap': 200,
              'contactCheckDaily': 200,
            },
            'remainingCapacity': {'phantoms': 200, 'contactChecks': 200},
            'tagCount': 0,
            'openObligationsCount': live.length,
          });
          final brief = {
            'id': room.id,
            'status': 'open',
            'relation': relation,
          };
          _expectKept(
            await viewer.read(stateTool, {'request_id': room.id}),
            brief,
          );
          final state = await viewer.read(stateTool, {
            'request_id': room.id,
            'expand': ['timing', 'permissions', 'links', 'obligations'],
            'links_limit': 1,
          });
          _expectKept(state, {
            ...brief,
            'permissions': permissions,
            'links': {'items': isEmpty, 'nextCursor': null},
          });
          _expectKept(state['timing'], {
            'createdAt': isA<String>(),
            'updatedAt': isA<String>(),
            'statusChangedAt': null,
            'startAt': null,
            'endAt': null,
            'deadlineDate': null,
          });
          if (user == room.helper) {
            expect(
              jsonRows((state['obligations']! as JsonObject)['items']).map(
                (o) => (o['kind'], o['stepId']),
              ),
              unorderedEquals([
                ('planChangePending', null),
                ('planStepDue', room.a.id),
              ]),
            );
          }
        }
      },
    );
  });
}
