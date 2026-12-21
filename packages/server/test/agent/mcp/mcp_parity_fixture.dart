import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';

/// Committed snapshot of every production tool's tools/list schemas under the
/// legacy protocol revision, with recorded legacy-shaped call arguments:
/// `{"revision": "2025-11-25", "tools": {name: {"inputSchema": {..},
/// "outputSchema": {..}, "legacyCalls": [{arguments}, ..]}}}`.
const legacySchemaSnapshot = '$plans/mcp-legacy-schemas.json';

/// What the recorded legacy calls name, seeded before the replay: a person
/// with a pending help offer on a Request the caller authored, and a phantom
/// on the caller's Field. Reads of a Request or person that does not exist
/// answer JSON-RPC -32602 by contract, so the replay needs them to exist.
const legacyCallPerson = 'U0a1b2c3d4e5f';
const legacyCallRequest = 'B0a1b2c3d4e5f';
const legacyCallPhantom = 'PH0a1b2c3d4e5f';

/// A file on a message the caller wrote in [legacyCallRequest], with its
/// bytes in the replay's in-memory object store.
const legacyCallAttachment = 'A0a1b2c3d4e5f';

/// Committed manifest that must fail the audit: it omits an advertised tool,
/// adds a row without evidence or reviewed reason and holds a blind exclusion.
/// Path relative to packages/server, where CI runs the checker.
const negativeManifest = 'tool/mcp_coverage/negative_manifest.json';

const coverageReport = '$plans/mcp-coverage.md';

/// The audit command as documented, run verbatim from the repo root.
const documentedAudit =
    'scripts/run_with_test_cleanup.sh -- bash -c '
    "'cd packages/server && dart tool/check_mcp_coverage.dart'";

/// Checker inputs a test points at a scratch copy, next to `--manifest=`:
/// the frozen legacy schema snapshot and the coverage report that holds the
/// machine-only provenance and access-rules entries.
const schemaSnapshotFlag = '--schema-snapshot';
const coverageDocFlag = '--coverage-doc';

/// The command the coverage report gives to refresh the frozen legacy schema
/// snapshot: a code span or code line that runs check_mcp_coverage, in a
/// paragraph naming the snapshot file, other than the plain audit.
String documentedSnapshotRefresh() {
  final snapshot = legacySchemaSnapshot.split('/').last;
  final report = File(coverageReport).readAsStringSync();
  final commands = <String>{
    for (final paragraph in report.split(RegExp(r'\n\s*\n')))
      if (paragraph.contains(snapshot))
        for (final candidate in [
          for (final m in RegExp('`([^`\n]+)`').allMatches(paragraph)) m[1]!,
          ...paragraph.split('\n'),
        ])
          if (candidate.contains('check_mcp_coverage') &&
              candidate.contains(' --'))
            candidate.trim().replaceFirst(RegExp(r'^\$\s*'), ''),
  };
  expect(
    commands,
    isNotEmpty,
    reason:
        '$coverageReport gives no check_mcp_coverage command that '
        'refreshes $snapshot',
  );
  return commands.first;
}

/// Runs the coverage checker from packages/server with raw [args].
Future<ProcessResult> runChecker(List<String> args) {
  expect(File(checker).existsSync(), isTrue, reason: 'No checker at $checker');
  return Process.run(Platform.resolvedExecutable, [
    checker,
    ...args,
  ]).timeout(const Duration(minutes: 3));
}

String writeScratchJson(String name, Object? json) =>
    (scratchFile(name)..writeAsStringSync(jsonEncode(json))).path;

String writeScratchText(String name, String text) =>
    (scratchFile(name)..writeAsStringSync(text)).path;

/// The single `label: N` summary line the checker printed on stdout.
int summaryCount(ProcessResult result, String label) {
  final out = '${result.stdout}';
  final lines = RegExp(
    '^${RegExp.escape(label)}: (\\d+)\$',
    multiLine: true,
  ).allMatches(out).toList();
  expect(
    lines,
    hasLength(1),
    reason: 'Expected one "$label: N" summary line in:\n$out\n${result.stderr}',
  );
  return int.parse(lines.single[1]!);
}

void expectAccepted(ProcessResult result, String what) {
  expect(
    result.exitCode,
    0,
    reason: 'Rejected $what:\n${result.stdout}\n${result.stderr}',
  );
}

/// Exit 1 with every one of [items] named on stderr.
void expectRejectedOnStderr(ProcessResult result, List<String> items) {
  final err = '${result.stderr}';
  expect(
    result.exitCode,
    1,
    reason: 'Accepted a defective input:\n${result.stdout}\n$err',
  );
  for (final item in items) {
    expect(err, contains(item), reason: 'stderr does not name $item:\n$err');
  }
}

InventoryJson rowById(InventoryJson manifest, String id) {
  final matches = inventoryRows(manifest).where((r) => r['id'] == id).toList();
  expect(matches, hasLength(1), reason: 'Manifest has no single row $id');
  return matches.single;
}
