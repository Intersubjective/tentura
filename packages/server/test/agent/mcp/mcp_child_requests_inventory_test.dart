@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_child_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _actions = {
  'gql.BeaconChildCreate': createChildTool,
  'gql.BeaconChildPreview': childPreviewTool,
  'gql.BeaconChildren': descendantsTool,
  'gql.BeaconHierarchyCapabilities': capabilitiesTool,
  'gql.BeaconParentReference': parentTool,
};

/// How the suites refer to each tool, besides its literal name.
const _constants = {
  createChildTool: 'createChildTool',
  childPreviewTool: 'childPreviewTool',
  descendantsTool: 'descendantsTool',
  capabilitiesTool: 'capabilitiesTool',
  parentTool: 'parentTool',
};

/// Whether the suite in [file], or a suite it runs, calls [tool] in a test.
/// Merely mentioning the name in a string or an expectation does not count.
/// Shared fixtures and inventory tests name every tool, so they prove nothing.
bool _calls(File file, String tool) {
  if (file.path.endsWith('_inventory_test.dart')) return false;
  final source = file.readAsStringSync();
  final directive = RegExp(r"^import\s+'([^']+)'[^;]*;", multiLine: true);
  final body = source.replaceAll(directive, '').replaceAll(RegExp('//.*'), '');
  final name = '(?:[\'"]$tool[\'"]|${_constants[tool]}\\b)';
  final request = [
    '\\.(?:call|read|hierarchy|expectUnavailableLikeUnknown)\\(\\s*$name',
    if (tool == createChildTool) r'\.(?:createDraft|draftUnder)\(',
  ].join('|');
  if (RegExp(r'\btest\(').hasMatch(body) && RegExp(request).hasMatch(body)) {
    return true;
  }
  return directive
      .allMatches(source)
      .map((m) => m[1]!)
      .where((uri) => !uri.contains(':') && uri.endsWith('_test.dart'))
      .any((uri) => _calls(File.fromUri(file.uri.resolve(uri)), tool));
}

String _scope(String tool) =>
    tool == createChildTool ? 'requests.write' : 'tentura.read';

Future<void> main() async {
  for (final MapEntry(key: id, value: tool) in _actions.entries) {
    test(
      'inventory row $id names its tool, scope and a test that calls the tool',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(
          row['status'],
          tool == createChildTool ? isIn(['partial', 'full']) : equals('full'),
        );
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains(_scope(tool)));
        expect(
          actionDescriptors(inventory)[tool],
          containsPair('scopes', [_scope(tool)]),
        );
        final path = row['testPath']! as String;
        expect(path, endsWith('_test.dart'));
        final evidence = File('$repoRoot/$path');
        expect(evidence.existsSync(), isTrue, reason: path);
        expect(
          _calls(evidence, tool),
          isTrue,
          reason: '$path has no test that calls $tool',
        );
      },
    );
  }
  test(
    'the documented coverage audit accepts the inventory with every child Request action covered',
    () async {
      await parity.expectCheckoutAudit();
      final inventory = readInventory();
      expect(
        [
          for (final id in _actions.keys)
            if (rowById(inventory, id)['status'] == 'missing') id,
        ],
        isEmpty,
      );
      final report = coverageArtifact('md').split('\n');
      for (final MapEntry(key: id, value: tool) in _actions.entries) {
        expect(
          report,
          contains(
            allOf(
              contains('`$id` ${rowById(inventory, id)['status']}'),
              contains(tool),
              contains(_scope(tool)),
            ),
          ),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
  test(
    'the coverage report gives the reproducible child Request regression command',
    () {
      expect(
        coverageArtifact('md'),
        contains(
          'scripts/run_tests.sh server-files test/agent/parity/h01_pg_test.dart',
        ),
      );
    },
  );
  for (final lang in ['ru', 'en']) {
    test(
      '$lang Requests guide explains how to create and navigate child Requests',
      () {
        final guide = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync();
        final sections = guide.split(RegExp('^#{1,4} ', multiLine: true));
        for (final tool in _actions.values) {
          final passage = sections
              .where(
                (s) => RegExp('\\b$tool\\b').hasMatch(s),
              )
              .map((s) => s.replaceAll(RegExp(r'tentura_\w+'), ''));
          expect(passage, isNotEmpty, reason: tool);
          expect(
            passage,
            contains(
              matches(
                RegExp(
                  lang == 'ru'
                      ? 'дочерн|родител|подзапрос|вложенн|дочк'
                      : r'\b(child|parent|subrequest|descendant|nested)',
                  caseSensitive: false,
                ),
              ),
            ),
            reason: tool,
          );
        }
      },
    );
  }
  await McpPgFixture.register('child_tools', (fixture) {
    for (final scope in ['tentura.read', 'requests.write']) {
      test(
        'tools/list advertises just the child actions granted by $scope',
        () async {
          final api = fixture();
          final token = (await api.issue(scopes: [scope])).access;
          final live = listedMcpTools(await listMcpTools(api.probe, token));
          final actions = {
            for (final entry in live)
              if (_actions.containsValue(entry['name'])) entry['name']: entry,
          };
          expect(
            actions.keys,
            unorderedEquals(
              _actions.values.where((tool) => _scope(tool) == scope),
            ),
          );
          for (final entry in actions.values) {
            expect(entry['securitySchemes'], [
              containsPair('scopes', [scope]),
            ]);
            expect(
              entry['annotations'],
              containsPair('readOnlyHint', scope == 'tentura.read'),
            );
          }
        },
      );
    }
    test(
      'frozen schemas match discovery and recorded calls still dispatch',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        expect(frozen.keys, containsAll(_actions.values));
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
            expect(entry[key], isA<InventoryJson>(), reason: '$name $key');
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
