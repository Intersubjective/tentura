/// The MCP parity audit as a continuing CI requirement: the static checks the
/// checker applies to manifest and report copies, the CI wiring and the
/// development guidance. Live tools/list checks are in
/// mcp_parity_ci_pg_test.dart.
@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_tool_registry_test.dart' as registry_baseline;

const _pipeline = '$repoRoot/.github/workflows/pipeline.yml';

// Each checker run is a full static audit (about 5 s alone, more when test
// files run in parallel); tests that run it three or more times need more
// than the default 30 s.
const _repeatedAudits = Timeout(Duration(minutes: 3));

/// A row that is not in the committed baseline manifest.
InventoryJson _addedRow({String? testPath, String? reviewedReason}) => {
  'id': 'gql.ParityProbeAddition',
  'action': 'Parity Probe Addition (query, probe)',
  'surface': 'GraphQL',
  'operation': 'ParityProbeAddition',
  'uiEntry':
      'packages/client/lib/features/settings/ui/screen/settings_screen.dart',
  'transport': 'GraphQL POST /api/v2/graphql (Tentura V2, client-routed)',
  'liveHandler':
      'packages/client/lib/features/settings/ui/screen/settings_screen.dart#SettingsScreen',
  'authorization': 'user session JWT',
  'inputSchema': 'variables of query ParityProbeAddition',
  'outputSchema': 'selection set of ParityProbeAddition',
  'tools': <String>[],
  'visibleUnder': <String>[],
  'status': 'missing',
  'owner': 'B01',
  'testPath':
      testPath ??
      'packages/server/test/agent/mcp/parity_probe_addition_missing_test.dart',
  'reviewedReason': ?reviewedReason,
};

void main() {
  // The parity requirement keeps the earlier MCP tool registry baseline
  // green: a change that breaks it fails this entrypoint too. The Postgres
  // baselines each own a Postgres fixture and run as their own files; the
  // coverage inventory baseline pins `.github` as untouched since the
  // inventory freeze, which this requirement has to change, so it is not
  // folded in here.
  group('unchanged baseline: tool registry', registry_baseline.main);

  test(
    'every agent MCP parity entrypoint is a plan milestone, runs in the CI '
    'pg shards and is listed in mcp-coverage.md, and the list names no '
    'missing file',
    () {
      final parityDir = Directory('test/agent/parity');
      expect(parityDir.existsSync(), isTrue);
      final entries = parityDir.listSync();
      // Only entrypoint files: no helpers, fixtures or subdirectories.
      expect(
        entries.whereType<Directory>().map((d) => d.path),
        isEmpty,
        reason: 'test/agent/parity holds entrypoint files only',
      );
      final files = entries
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      expect(files, isNotEmpty);

      // An entrypoint is named after a milestone code of the delivery plan
      // (B07, N01, M01, ...): `<code>_pg_test.dart`, lower case.
      final plan = File(
        '$repoRoot/docs/plans/mcp-community-parity.md',
      ).readAsStringSync();
      final milestones = RegExp(
        r'\b[A-Z][0-9]{2}\b',
      ).allMatches(plan).map((m) => m[0]!.toLowerCase()).toSet();
      final entrypoint = RegExp(r'^([a-z][0-9]{2})_pg_test\.dart$');
      for (final name in files) {
        final match = entrypoint.firstMatch(name);
        expect(
          match,
          isNotNull,
          reason:
              'test/agent/parity/$name is not a `<milestone>_pg_test.dart` '
              'entrypoint',
        );
        expect(
          milestones,
          contains(match![1]),
          reason:
              'test/agent/parity/$name names no milestone of '
              'mcp-community-parity.md',
        );
        // The CI pg shards select files by their `pg` tag
        // (scripts/ci_select_tests.py --tag pg).
        expect(
          File('${parityDir.path}/$name').readAsStringSync(),
          matches(RegExp(r"^@Tags\(\[[^\]]*'pg'", multiLine: true)),
          reason: 'test/agent/parity/$name carries no `pg` tag, so CI skips it',
        );
      }

      // The parity section lists exactly the entrypoints on disk, and no
      // evidence path in the report names a parity file that does not exist.
      final coverage = File(coverageReport).readAsStringSync();
      final section = RegExp(
        '^### Agent parity regression tests.*?(?=^#)',
        multiLine: true,
        dotAll: true,
      ).firstMatch(coverage);
      expect(
        section,
        isNotNull,
        reason:
            'mcp-coverage.md has no "Agent parity regression tests" section',
      );
      final listed = RegExp(
        r'\b[a-z][0-9]{2}_pg_test\.dart\b',
      ).allMatches(section![0]!).map((m) => m[0]!).toSet();
      expect(
        listed,
        files,
        reason:
            'The "Agent parity regression tests" section of mcp-coverage.md '
            'must list exactly the files in test/agent/parity',
      );
      final cited = RegExp(
        r'test/agent/parity/([\w.]+\.dart)',
      ).allMatches(coverage).map((m) => m[1]!).toSet();
      expect(
        cited.difference(files),
        isEmpty,
        reason: 'mcp-coverage.md cites parity files that do not exist',
      );
    },
  );

  group('Non-GraphQL checklist', () {
    test(
      'a routed client screen without its navigation row fails the audit and counts as an unlisted screen',
      () async {
        final manifest = readInventory();
        inventoryRows(
          manifest,
        ).remove(rowById(manifest, 'screen.SettingsScreen'));
        final result = await runChecker([
          '--static-only',
          '--manifest=${writeScratchJson('manifest.json', manifest)}',
        ]);
        expectRejectedOnStderr(result, ['SettingsScreen']);
        expect(summaryCount(result, 'unlisted screens'), 1);
        expect(summaryCount(result, 'unlisted device calls'), 0);
      },
    );

    // One call site per device-call kind the non-GraphQL checklist covers.
    const deviceKinds = {
      'clipboard': 'device.debug_error_overlay.copyTextToClipboard.1',
      'share': 'device.room_file_save_native.SharePlus.1',
      'link launch': 'device.account_case.launchUri.1',
      'file picker': 'device.contact_import_file.FilePicker.1',
      'image picker': 'device.phantom_actions.pickImage.1',
      'local storage':
          'device.contact_import_operation_store.SharedPreferences.1',
      'secure storage': 'device.local_secure_storage.FlutterSecureStorage.1',
    };
    for (final MapEntry(key: kind, value: id) in deviceKinds.entries) {
      test(
        'a $kind call site without its own row fails the audit and counts as an unlisted device call',
        () async {
          final manifest = readInventory();
          final row = rowById(manifest, id);
          final file = '${row['uiEntry']}'.split('/').last;
          final call = row['deviceCall'];
          expect(file, endsWith('.dart'));
          expect(
            call,
            isA<String>().having((c) => c.trim(), 'trimmed', isNotEmpty),
            reason: '$id names no deviceCall',
          );
          inventoryRows(manifest).remove(row);
          final result = await runChecker([
            '--static-only',
            '--manifest=${writeScratchJson('manifest.json', manifest)}',
          ]);
          expectRejectedOnStderr(result, [file, call! as String]);
          expect(summaryCount(result, 'unlisted device calls'), 1);
          expect(summaryCount(result, 'unlisted screens'), 0);
        },
      );
    }

    test(
      'the committed inventory lists every routed screen and device call site',
      () async {
        final result = await runChecker(['--static-only']);
        expectAccepted(result, 'the committed inventory');
        expect(summaryCount(result, 'unlisted screens'), 0);
        expect(summaryCount(result, 'unlisted device calls'), 0);
        expect(summaryCount(result, 'problems'), 0);
      },
    );
  });

  test(
    'a row added after the baseline needs an existing test path or a reviewed reason',
    () async {
      Future<ProcessResult> audit(InventoryJson row) {
        final manifest = readInventory();
        inventoryRows(manifest).add(row);
        return runChecker([
          '--static-only',
          '--manifest=${writeScratchJson('manifest.json', manifest)}',
        ]);
      }

      expectRejectedOnStderr(await audit(_addedRow()), [
        'row gql.ParityProbeAddition: no evidence or reviewed reason',
      ]);
      expectRejectedOnStderr(await audit(_addedRow(reviewedReason: '   ')), [
        'row gql.ParityProbeAddition: no evidence or reviewed reason',
      ]);
      expectAccepted(
        await audit(
          _addedRow(
            testPath:
                'packages/server/test/agent/mcp/mcp_coverage_inventory_test.dart',
          ),
        ),
        'a new row whose test path exists',
      );
      expectAccepted(
        await audit(
          _addedRow(
            reviewedReason:
                'Probe row: the query ships with its test in the next change',
          ),
        ),
        'a new row with a reviewed reason',
      );
    },
    timeout: _repeatedAudits,
  );

  test(
    'an exclusion with a category but no specific justification fails the audit naming the row',
    () async {
      for (final blank in [null, '', '  ']) {
        final manifest = readInventory();
        final row = rowById(manifest, 'gql.AgentGrantRevoke');
        expect(row['status'], 'excluded');
        if (blank == null) {
          row.remove('exclusionReason');
        } else {
          row['exclusionReason'] = blank;
        }
        expectRejectedOnStderr(
          await runChecker([
            '--static-only',
            '--manifest=${writeScratchJson('manifest.json', manifest)}',
          ]),
          ['gql.AgentGrantRevoke'],
        );
      }
    },
    timeout: _repeatedAudits,
  );

  test(
    'a machine-only production tool counts only with an authorization and a documented provenance and access-rules entry',
    () async {
      const tool = 'tentura_contacts_check';
      final report = File(coverageReport).readAsStringSync();
      expect(
        report,
        contains(tool),
        reason: '$coverageReport documents no provenance for $tool',
      );
      final entry = report
          .split(RegExp(r'\n\s*\n'))
          .where((paragraph) => paragraph.contains(tool))
          .join('\n');
      expect(entry, matches(RegExp('provenance', caseSensitive: false)));
      expect(entry, matches(RegExp('access', caseSensitive: false)));

      expectAccepted(
        await runChecker(['--static-only', '$coverageDocFlag=$coverageReport']),
        'the committed report',
      );

      final undocumented = report
          .split('\n')
          .where((line) => !line.contains(tool))
          .join('\n');
      expectRejectedOnStderr(
        await runChecker([
          '--static-only',
          '$coverageDocFlag=${writeScratchText('mcp-coverage.md', undocumented)}',
        ]),
        [tool],
      );

      for (final blank in [null, '', ' ']) {
        final manifest = readInventory();
        final row = rowById(manifest, 'mcp.$tool');
        if (blank == null) {
          row.remove('authorization');
        } else {
          row['authorization'] = blank;
        }
        expectRejectedOnStderr(
          await runChecker([
            '--static-only',
            '--manifest=${writeScratchJson('manifest.json', manifest)}',
          ]),
          [tool],
        );
      }
    },
    timeout: _repeatedAudits,
  );

  group('CI', () {
    test(
      'every push and PR runs the live audit and the negative fixture in an ungated job that fails on a non-zero exit',
      () {
        final lines = File(_pipeline).readAsLinesSync();
        final triggers = _topLevelBlock(lines, 'on');
        for (final event in ['push', 'pull_request']) {
          expect(
            triggers.any((l) => RegExp('^  $event:').hasMatch(l)),
            isTrue,
            reason: 'pipeline.yml does not run on $event',
          );
        }

        final invocations = [
          for (var i = 0; i < lines.length; i++)
            if (lines[i].contains('check_mcp_coverage.dart')) i,
        ];
        expect(invocations, isNotEmpty, reason: 'CI never runs the audit');

        final full = invocations.where((i) {
          final line = lines[i].trim();
          return line.contains('dart tool/check_mcp_coverage.dart') &&
              !line.startsWith('!') &&
              !line.contains('--static-only') &&
              !line.contains('--manifest');
        }).toList();
        expect(
          full,
          isNotEmpty,
          reason: 'No CI step runs the full live audit from packages/server',
        );
        final negative = invocations.where((i) {
          final line = lines[i].trim();
          return line.startsWith('!') &&
              line.contains('dart tool/check_mcp_coverage.dart') &&
              line.contains('--manifest=');
        }).toList();
        expect(
          negative,
          isNotEmpty,
          reason: 'No CI step asserts the negative fixture fails the audit',
        );
        for (final i in negative) {
          final path = RegExp(r'--manifest=(\S+)').firstMatch(lines[i])![1]!;
          expect(path, endsWith(negativeManifest), reason: lines[i]);
          expect(File(negativeManifest).existsSync(), isTrue);
        }

        for (final i in [...full, ...negative]) {
          final line = lines[i];
          expect(line, isNot(contains('|| true')), reason: line);
          final job = _enclosingJob(lines, i);
          final where = 'job ${job.name}: ${line.trim()}';
          // The job and every job it waits for must run on push and PR alike:
          // a skipped dependency skips the job too.
          for (final name in _jobWithNeeds(lines, job.name)) {
            final dep = _jobByName(lines, name);
            final body = lines.sublist(dep.start, dep.end);
            final via = name == job.name ? where : '$where (needs $name)';
            expect(
              body.where((l) => RegExp('^    if:').hasMatch(l)),
              isEmpty,
              reason: '$via is skipped by a job condition',
            );
            expect(
              body.where(
                (l) => RegExp(r'continue-on-error:\s*true').hasMatch(l),
              ),
              isEmpty,
              reason: '$via ignores failure',
            );
          }
          final body = lines.sublist(job.start, job.end);
          expect(
            body.where((l) => l.contains('needs.changes.outputs')),
            isEmpty,
            reason: '$where depends on which paths changed',
          );
          // Postgres must be started and migrated before the live probe.
          final before = [
            for (var k = job.start; k < i; k++)
              if (!lines[k].trim().startsWith('#')) k,
          ];
          final postgresStart = before.where(
            (k) => RegExp(
              '(docker run|image:).*postgres|postgres.*(docker run|image:)|'
              r'^\s*postgres:\s*$',
              caseSensitive: false,
            ).hasMatch(lines[k]),
          );
          expect(
            postgresStart,
            isNotEmpty,
            reason: '$where starts no Postgres before the live probe',
          );
          final migrated = before.where(
            (k) =>
                k > postgresStart.first &&
                RegExp(
                  r'run_migrations|\bmigrate\b',
                ).hasMatch(lines[k]),
          );
          expect(
            migrated,
            isNotEmpty,
            reason:
                '$where runs no migrations on that Postgres before the '
                'live probe',
          );
          final step = _enclosingStep(lines, job.start, i);
          for (final l in lines.sublist(step, i)) {
            if (RegExp(r'^\s*if:').hasMatch(l)) {
              expect(
                l.split('if:').last.trim(),
                isIn(['always()', 'success()', '!cancelled()']),
                reason: '$where is gated by a step condition: $l',
              );
            }
          }
          for (final condition in _openShellConditions(
            lines.sublist(step, i),
          )) {
            expect(
              condition,
              isNot(
                matches(
                  RegExp(
                    r'_MODE|outputs|changed|EVENT_NAME|github\.event|GITHUB_REF',
                  ),
                ),
              ),
              reason: '$where runs only inside: $condition',
            );
          }
        }
      },
    );
  });

  test(
    'AGENTS.md and the development guidance name the parity check and how to add evidence, record removals and refresh the frozen schemas',
    () {
      final snapshot = legacySchemaSnapshot.split('/').last;
      final docs = {
        'AGENTS.md': File('$repoRoot/AGENTS.md').readAsStringSync(),
        'docs/ci.md': File('$repoRoot/docs/ci.md').readAsStringSync(),
        'docs/plans/mcp-coverage.md': File(coverageReport).readAsStringSync(),
      };
      // Each instruction must sit in one paragraph (or list item block) that
      // names both the thing to edit and what it does, not as a stray word.
      List<String> paragraphs(String text) => text.split(RegExp(r'\n\s*\n'));
      bool explains(String text, List<Pattern> terms) => paragraphs(text).any(
        (p) => terms.every(
          (t) => t is RegExp ? t.hasMatch(p) : p.contains(t),
        ),
      );
      for (final MapEntry(key: name, value: text) in docs.entries) {
        expect(
          text,
          contains('check_mcp_coverage'),
          reason: '$name does not name the parity check command',
        );
        expect(
          explains(text, ['testPath', 'reviewedReason']),
          isTrue,
          reason:
              '$name does not explain that a new row needs an existing '
              'testPath or a reviewedReason',
        );
        expect(
          explains(text, [
            RegExp('remov', caseSensitive: false),
            'reviewedReason',
          ]),
          isTrue,
          reason:
              '$name does not explain how to record a reviewed removal '
              '(a removal entry with its reviewedReason)',
        );
        expect(
          explains(text, [snapshot, 'check_mcp_coverage']),
          isTrue,
          reason:
              '$name does not give the check_mcp_coverage command that '
              'refreshes $snapshot',
        );
      }
      final coverage = docs['docs/plans/mcp-coverage.md']!;
      expect(
        explains(coverage, ['exclusionReason', 'exclusion']),
        isTrue,
        reason: 'mcp-coverage.md does not explain exclusionReason',
      );
      expect(coverage, contains(negativeManifest.split('/').last));
    },
  );
}

/// Lines of the top-level YAML block [key] (without the `key:` line).
List<String> _topLevelBlock(List<String> lines, String key) {
  final start = lines.indexWhere((l) => RegExp('^$key:').hasMatch(l));
  expect(start, isNot(-1), reason: 'pipeline.yml has no top-level $key');
  return lines
      .skip(start + 1)
      .takeWhile((l) => l.isEmpty || !RegExp(r'^\S').hasMatch(l))
      .toList();
}

({String name, int start, int end}) _jobByName(
  List<String> lines,
  String name,
) {
  final start = lines.indexWhere((l) => RegExp('^  $name:\\s*\$').hasMatch(l));
  expect(start, isNot(-1), reason: 'pipeline.yml has no job $name');
  return _enclosingJob(lines, start);
}

/// [job] and every job it transitively `needs`.
Set<String> _jobWithNeeds(List<String> lines, String job) {
  final seen = <String>{};
  final queue = [job];
  while (queue.isNotEmpty) {
    final name = queue.removeLast();
    if (!seen.add(name)) continue;
    final found = _jobByName(lines, name);
    final body = lines.sublist(found.start, found.end);
    for (var k = 0; k < body.length; k++) {
      final m = RegExp(r'^    needs:\s*(.*)$').firstMatch(body[k]);
      if (m == null) continue;
      final inline = m[1]!.trim();
      if (inline.isNotEmpty) {
        queue.addAll(
          inline
              .replaceAll(RegExp(r'[\[\]]'), '')
              .split(',')
              .map((n) => n.trim())
              .where((n) => n.isNotEmpty),
        );
      } else {
        for (var j = k + 1; j < body.length; j++) {
          final item = RegExp(r'^      - ([\w-]+)').firstMatch(body[j]);
          if (item == null) break;
          queue.add(item[1]!);
        }
      }
    }
  }
  return seen;
}

/// Top-level job (two-space key under `jobs:`) containing line [index].
({String name, int start, int end}) _enclosingJob(
  List<String> lines,
  int index,
) {
  final header = RegExp(r'^  ([\w-]+):\s*$');
  var start = index;
  while (start > 0 && !header.hasMatch(lines[start])) {
    start--;
  }
  var end = index + 1;
  while (end < lines.length &&
      !header.hasMatch(lines[end]) &&
      !RegExp(r'^\S').hasMatch(lines[end])) {
    end++;
  }
  return (name: header.firstMatch(lines[start])![1]!, start: start, end: end);
}

/// Index of the `- name:`/`- uses:` line that starts the step holding [index].
int _enclosingStep(List<String> lines, int jobStart, int index) {
  var i = index;
  while (i > jobStart && !RegExp('^      - ').hasMatch(lines[i])) {
    i--;
  }
  return i;
}

/// Shell `if`/`case` conditions still open at the end of [script].
List<String> _openShellConditions(List<String> script) {
  final open = <String>[];
  for (final raw in script) {
    final line = raw.trim();
    if (line.startsWith('#')) continue;
    final opens = RegExp(r'(^|;\s*|\s)if\s').allMatches(line).length;
    final closes = RegExp(r'(^|;\s*)fi\b').allMatches(line).length;
    if (RegExp(r'^case\s').hasMatch(line)) open.add(line);
    if (RegExp(r'^esac\b').hasMatch(line) && open.isNotEmpty) {
      open.removeLast();
    }
    if (opens > closes) open.add(line);
    for (var c = closes - opens; c > 0 && open.isNotEmpty; c--) {
      open.removeLast();
    }
  }
  return open;
}
