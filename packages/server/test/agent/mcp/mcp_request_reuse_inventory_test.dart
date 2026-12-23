@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../posts/mcp_post_create_request_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_tool_evidence_fixture.dart';
import 'mcp_transport_fixture.dart';

typedef _Action = ({
  String tool,
  String constant,
  String scope,
  List<String> helpers,
});

const _actions = <String, _Action>{
  'gql.BeaconFork': (
    tool: reuseTool,
    constant: 'reuseTool',
    scope: 'requests.write',
    helpers: ['reuse'],
  ),
  'gql.PostBudFromPost': (
    tool: createFromPostTool,
    constant: 'createFromPostTool',
    scope: 'requests.write',
    helpers: ['grow'],
  ),
  'gql.PostBudInviteCandidates': (
    tool: candidatesTool,
    constant: 'candidatesTool',
    scope: 'tentura.read',
    helpers: [],
  ),
  'gql.BeaconBudObservers': (
    tool: inviteCandidatesTool,
    constant: 'inviteCandidatesTool',
    scope: 'tentura.read',
    helpers: [],
  ),
  'gql.BeaconPromotionSource': (
    tool: promotionSourceTool,
    constant: 'promotionSourceTool',
    scope: 'tentura.read',
    helpers: [],
  ),
  'gql.BeaconChildCreate': (
    tool: createChildTool,
    constant: 'createChildTool',
    scope: 'requests.write',
    helpers: ['createDraft', 'draftUnder'],
  ),
};

final _newActions = _actions.values.where((a) => a.tool != createChildTool);

Future<void> main() async {
  for (final MapEntry(key: id, value: action) in _actions.entries) {
    test(
      'inventory row $id is full and names its tool, scope and a test that calls the tool',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(row['status'], 'full');
        expect(names(row, 'tools'), contains(action.tool));
        expect(row['authorization'], contains(action.scope));
        expect(
          actionDescriptors(inventory)[action.tool],
          containsPair('scopes', contains(action.scope)),
        );
        final path = row['testPath']! as String;
        expect(path, endsWith('_test.dart'));
        final evidence = File('$repoRoot/$path');
        expect(evidence.existsSync(), isTrue, reason: path);
        expect(
          suiteCalls(
            evidence,
            action.tool,
            constant: action.constant,
            helpers: action.helpers,
          ),
          isTrue,
          reason: '$path has no test that calls ${action.tool}',
        );
      },
    );
  }

  test(
    'the documented coverage audit accepts the inventory and the report lists every action as full',
    () async {
      final report = coverageArtifact('md').split('\n');
      for (final MapEntry(key: id, value: action) in _actions.entries) {
        expect(
          report,
          contains(
            allOf(
              contains('`$id` full'),
              contains(action.tool),
              contains(action.scope),
            ),
          ),
        );
      }
      await parity.expectCheckoutAudit();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the coverage report gives the reproducible reuse and growth regression command',
    () {
      expect(
        coverageArtifact('md'),
        contains(
          'scripts/run_tests.sh server-files test/agent/parity/h02_pg_test.dart',
        ),
      );
    },
  );

  for (final (lang, atOnce, askFirst) in [
    (
      'en',
      '(publish|goes live)[^.]*(at once|immediately|right away|straight away)|(at once|immediately|right away|straight away)[^.]*(publish|goes live)',
      r'\bask\b',
    ),
    (
      'ru',
      '(публику|опубликов)[^.]*(сразу|немедленно|тут же)|(сразу|немедленно|тут же)[^.]*(публику|опубликов)',
      'спрос|спраш',
    ),
  ]) {
    test(
      '$lang Requests guide explains each tool, and that growing a Request publishes at once and needs the user’s word first',
      () {
        final guide = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync();
        for (final action in _newActions) {
          expect(guide, matches(RegExp('\\b${action.tool}\\b')));
        }
        expect(guide, contains('source_message_id'));
        final growing = guide
            .split(RegExp('^#{1,4} ', multiLine: true))
            .where((s) => s.contains(createFromPostTool))
            .join('\n');
        for (final pattern in [atOnce, askFirst]) {
          expect(
            growing,
            matches(RegExp(pattern, caseSensitive: false, unicode: true)),
          );
        }
      },
    );
  }

  await McpPgFixture.register('reuse_tools', (fixture) {
    test('each new tool is discoverable under its own scope only', () async {
      final api = fixture();
      final seen = <String, Set<Object?>>{};
      for (final scope in authorizeScopes) {
        await api.oauth.reset();
        final token = (await api.issue(scopes: [scope])).access;
        final live = listedMcpTools(await listMcpTools(api.probe, token));
        for (final action in _newActions) {
          for (final entry in live.where((t) => t['name'] == action.tool)) {
            (seen[action.tool] ??= {}).add(scope);
            expect(
              entry['annotations'],
              containsPair('readOnlyHint', scope == 'tentura.read'),
            );
          }
        }
      }
      expect(seen, {
        for (final action in _newActions) action.tool: {action.scope},
      });
    });

    test(
      'frozen schemas match discovery and every recorded call still dispatches',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        expect(frozen.keys, containsAll(_actions.values.map((a) => a.tool)));
        // Starting a child from a message is an addition: calls recorded
        // before it stay in the snapshot and stay valid.
        final child = frozen[createChildTool]! as InventoryJson;
        final input = child['inputSchema']! as InventoryJson;
        expect(input['properties'], contains('source_message_id'));
        expect(input['required'], isNot(contains('source_message_id')));
        expect(
          child['legacyCalls'],
          contains(
            isA<InventoryJson>().having(
              (call) => call.keys,
              'arguments',
              isNot(contains('source_message_id')),
            ),
          ),
        );

        final api = fixture();
        final grant = await api.issue(scopes: authorizeScopes);
        final live = {
          for (final tool in listedMcpTools(
            await listMcpTools(
              api.probe,
              grant.access,
              revision: snapshot['revision']! as String,
            ),
          ))
            tool['name']: tool,
        };
        expect(live.keys, unorderedEquals(frozen.keys));
        for (final name in frozen.keys) {
          final entry = frozen[name]! as InventoryJson;
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(live[name]![key], entry[key], reason: '$name $key');
          }
          expect(entry['legacyCalls'], isNotEmpty, reason: name);
        }
        await api.oauth.reset();
        await parity.expectLegacyCalls(api);
      },
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }, beforeStart: parity.installLegacyCallStorage);
}
