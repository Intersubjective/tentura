import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

typedef InventoryJson = Map<String, Object?>;

const repoRoot = '../..';
const plans = '$repoRoot/docs/plans';
const checker = 'tool/check_mcp_coverage.dart';
const statuses = {'full', 'partial', 'missing', 'excluded'};

String coverageArtifact(String extension) {
  final file = File('$plans/mcp-coverage.$extension');
  expect(file.existsSync(), isTrue, reason: 'No published ${file.path}');
  return file.readAsStringSync();
}

InventoryJson readInventory() =>
    jsonDecode(coverageArtifact('json')) as InventoryJson;

List<InventoryJson> inventoryRows(InventoryJson inventory) {
  final rows = (inventory['rows']! as List).cast<InventoryJson>();
  expect(rows, isNotEmpty, reason: 'No actions inventoried');
  return rows;
}

List<String> names(InventoryJson row, String key) =>
    (row[key]! as List).cast<String>();

Map<String, int> statusCounts(List<InventoryJson> rows) => {
  for (final status in statuses)
    status: rows.where((row) => row['status'] == status).length,
};

File scratchFile(String name) {
  final dir = Directory.systemTemp.createTempSync('coverage-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return File('${dir.path}/$name');
}

Future<ProcessResult> checkCoverage({
  bool staticOnly = false,
  InventoryJson? manifest,
  String? clientLib,
  String? router,
}) async {
  expect(
    File(checker).existsSync(),
    isTrue,
    reason: 'No runnable coverage audit at $checker',
  );
  final copy = manifest == null
      ? null
      : (scratchFile('mcp-coverage.json')
          ..writeAsStringSync(jsonEncode(manifest)));
  return Process.run(Platform.resolvedExecutable, [
    checker,
    if (staticOnly) '--static-only',
    if (copy != null) '--manifest=${copy.path}',
    if (clientLib != null) '--client-lib=$clientLib',
    if (router != null) '--router=$router',
  ]);
}

void expectRejected(ProcessResult result, String item) {
  final output = '${result.stdout}\n${result.stderr}';
  expect(
    result.exitCode,
    isNot(0),
    reason: 'Accepted omission of $item: $output',
  );
  expect(output, contains(item));
}

/// Commit the audit was taken at, as recorded in the report.
String baselineCommit() {
  final match = RegExp(
    r'baseline[^\n]*?\b([0-9a-f]{7,40})\b',
    caseSensitive: false,
  ).firstMatch(coverageArtifact('md'));
  expect(match, isNotNull, reason: 'Report records no baseline commit');
  final commit = match![1]!;
  final verify = Process.runSync('git', [
    'rev-parse',
    '--verify',
    '$commit^{commit}',
  ], workingDirectory: repoRoot);
  expect(verify.exitCode, 0, reason: 'Unknown baseline commit $commit');
  return commit;
}

/// Files changed under [paths] between the baseline and the working tree
/// (HEAD plus any uncommitted edits).
List<String> changedSinceBaseline(List<String> paths) {
  final baseline = baselineCommit();
  final diff = Process.runSync('git', [
    'diff',
    '--name-only',
    baseline,
    '--',
    ...paths,
  ], workingDirectory: repoRoot);
  expect(diff.exitCode, 0, reason: '${diff.stderr}');
  final untracked = Process.runSync('git', [
    'ls-files',
    '--others',
    '--exclude-standard',
    '--',
    ...paths,
  ], workingDirectory: repoRoot);
  expect(untracked.exitCode, 0, reason: '${untracked.stderr}');
  return '${diff.stdout}\n${untracked.stdout}'
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .toList();
}

const surfaces = {'GraphQL', 'non-GQL', 'REST/media', 'MCP-only'};

/// Text fields every row must carry, plus the ones its surface and status
/// make mandatory.
List<String> requiredTextFields(InventoryJson row) => [
  'id',
  'action',
  'surface',
  'status',
  'uiEntry',
  'transport',
  'liveHandler',
  'authorization',
  'inputSchema',
  'outputSchema',
  'testPath',
  if (row['surface'] == 'GraphQL') 'operation',
  if (row['surface'] == 'REST/media') 'route',
  if (row['status'] == 'excluded') 'exclusion',
  if (row['status'] == 'missing' || row['status'] == 'partial') 'owner',
];

/// List fields every row must carry: tool names and the grants that see them.
const requiredListFields = ['tools', 'visibleUnder'];
