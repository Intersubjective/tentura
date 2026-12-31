@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../agent/mcp/mcp_coverage_fixture.dart' show shallowCiHistorySkip;
import 'statement_contract_fixture.dart';

const _plans = 'docs/plans';
const _server = 'packages/server/lib';
const _controllers = '$_server/api/controllers';
const _graphql = '$_controllers/graphql';
const _migration = '$_server/data/database/migration';
const _registry = '$_migration/_migrations.dart';
const _client = 'packages/client/lib';
const _coverage = '$_plans/mcp-coverage.json';
const _checker = 'scripts/statement_search/check_inventory.py';
const _canary = 'test/statement_search/a01_toolchain_canary_test.dart';
const _categories = {
  'serverReaders',
  'writes',
  'clientDocuments',
  'schemaFields',
  'hasura',
  'jobs',
  'mcpTools',
  'tests',
  'fixtures',
  'seeds',
  'persistedKeys',
  'legal',
  'deepLinks',
  'telemetry',
  'migrations',
};

final _plan = artifact('$_plans/capability-alloy.md').readAsStringSync();
final _owners = RegExp(
  r'^### ([A-Z]\d\d) ·',
  multiLine: true,
).allMatches(_plan).map((match) => match[1]!).toSet();
List<String> _migrationIds(String source) => RegExp(
  r'^  (m\d{4}[a-z]?),$',
  multiLine: true,
).allMatches(source).map((match) => match[1]!).toList();

final _registered = _migrationIds(artifact(_registry).readAsStringSync());

String _git(List<String> arguments) {
  final result = Process.runSync('git', arguments, workingDirectory: repo.path);
  expect(result.exitCode, 0, reason: '$arguments: ${result.stderr}');
  return result.stdout.toString().trim();
}

// Before landing, compare with this checkout. Afterwards, retain the original
// registry boundary so unrelated migrations never require a fixture rewrite.
String _landing(String document) => _git([
  'log',
  '-1',
  '--diff-filter=A',
  '--format=%H',
  '--',
  '$contractDir/$document.json',
]);

const _limits = {
  'pilotAccounts',
  'pilotStatements',
  'authorLimit',
  'pairLimit',
  'cooldown',
  'pendingExpiry',
  'undo',
  'reportRetention',
  'returnNoteRetention',
  'keywordP95',
  'hybridP95',
  'encoderRss',
  'usefulTopThree',
  'sqlBudget',
};

String _digest(File file) => sha256.convert(file.readAsBytesSync()).toString();

void _dated(Json record) {
  final date = record['date']! as String;
  expect(date, matches(r'^\d{4}-\d{2}-\d{2}$'));
  expect(DateTime.parse(date).toIso8601String().split('T').first, date);
  expect(record['commit'], matches(r'^[a-f0-9]{9,40}$'));
}

void _versioned(Json record) {
  expect(
    record['version'],
    isA<int>().having((v) => v, 'version', greaterThan(0)),
  );
  expect(_owners, contains(record['owner']), reason: '$record');
}

// Exercise the same entrypoint on the checkout and on an independent source
// tree. A copied tree must pass *before* any corruption is introduced.
String _check(Directory root, {String? violation}) {
  final run = Process.runSync('python3', [
    artifact(_checker).path,
    '--root',
    root.path,
  ], workingDirectory: root.path);
  final report = '${run.stdout}\n${run.stderr}';
  if (violation == null) {
    expect(run.exitCode, 0, reason: report);
  } else {
    expect(run.exitCode, isNot(0), reason: 'Accepted $violation: $report');
    expect(report, contains(violation), reason: report);
  }
  return report;
}

Directory _snapshot({Set<String> omitTests = const {}}) {
  artifact(_checker);
  final temp = Directory.systemTemp.createTempSync('statement-contract-');
  void copy(Directory dir, String relative) {
    for (final entity in dir.listSync(followLinks: false)) {
      final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (const {
        '.git',
        '.dart_tool',
        'build',
        'node_modules',
        '_g',
        '.alloy',
        '.venv',
        'coverage',
        '.gradle',
        'target',
        '.idea',
        '__pycache__',
        '.env',
      }.contains(name)) {
        continue;
      }
      final path = '$relative/$name';
      if (omitTests.contains(path.substring(1))) continue;
      if (entity is Directory) {
        copy(entity, path);
      } else if (entity is File &&
          RegExp(
            r'\.(dart|md|json|graphql|gql|sql|ya?ml|html|arb|sh|py|js|ts|txt|csv|toml)$',
          ).hasMatch(name) &&
          (path == '/$_server/app/di.config.dart' ||
              !RegExp(
                r'\.(g|freezed|gr|config|schema|gql)\.dart$',
              ).hasMatch(name))) {
        final dest = File('${temp.path}$path');
        dest.parent.createSync(recursive: true);
        entity.copySync(dest.path);
      }
    }
  }

  try {
    copy(repo, '');
    if (omitTests.isNotEmpty) {
      final inventory = contract('inventory');
      (inventory['rows']! as List).removeWhere(
        (row) => omitTests.contains((row as Json)['path']),
      );
      File(
        '${temp.path}/$contractDir/inventory.json',
      ).writeAsStringSync(jsonEncode(inventory));
    }
    _check(temp);
    return temp;
  } on Object {
    temp.deleteSync(recursive: true);
    rethrow;
  }
}

// Keep one source snapshot; always restore bytes, including after a failure.
Directory? _scratch;
void _probe(
  Map<String, String> changes, {
  String? violation,
  Directory? snapshot,
}) {
  final root = snapshot ?? (_scratch ??= _snapshot());
  final originals = <File, List<int>?>{};
  try {
    for (final entry in changes.entries) {
      final file = File('${root.path}/${entry.key}');
      originals[file] = file.existsSync() ? file.readAsBytesSync() : null;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    _check(root, violation: violation);
  } finally {
    for (final MapEntry(key: file, value: bytes) in originals.entries) {
      if (bytes == null) {
        file.deleteSync();
      } else {
        file.writeAsBytesSync(bytes);
      }
    }
  }
}

void _reject(String name, String issue, void Function(Json) edit) {
  final document = contract(name);
  edit(document);
  _probe({'$contractDir/$name.json': jsonEncode(document)}, violation: issue);
}

void main() {
  test(
    'retired storage leaves no pending removals and keeps invitation prompts',
    () {
      final inventory = rows(contract('inventory'), 'rows');
      final pending = <String>[];
      for (final row in inventory) {
        if (row['owner'] != 'X07' || row['decision'] != 'remove') continue;
        final symbol = row['symbol']! as String;
        final file = File('${repo.path}/${row['path']}');
        if (file.existsSync() && file.readAsStringSync().contains(symbol)) {
          pending.add('${row['path']}: $symbol');
        }
      }
      expect(pending, isEmpty);
      _check(repo);
      expect(
        inventory
            .where((r) => r['symbol'] == 'InviteSeedPromptStates')
            .map((r) => r['decision']),
        contains('preserve'),
      );
    },
  );

  group('Engine retirement inventory', () {
    test(
      'no pending engine removals or slug and help-type validation remain',
      () {
        final pending = <String>[];
        for (final row in rows(contract('inventory'), 'rows')) {
          if (row['owner'] != 'X06' || row['decision'] != 'remove') continue;
          final source = File('${repo.path}/${row['path']}');
          final symbol = row['symbol']! as String;
          if (source.existsSync() &&
              source.readAsStringSync().contains(symbol)) {
            pending.add('${row['path']}: $symbol');
          }
        }
        // A file can lose its inventory anchor but still export the validator.
        final taxonomy = RegExp(
          r'\b(kCapabilitySlugOrder|kAllowedCapabilitySlugs|validateCapabilitySlugPayload|isAllowedHelpType|kMaxHelpOfferHelpTypes)\b',
        );
        for (final path in ['lib', '$_server/domain']) {
          for (final file in Directory(
            '${repo.path}/$path',
          ).listSync(recursive: true, followLinks: false).whereType<File>()) {
            if (!file.path.endsWith('.dart')) continue;
            for (final match in taxonomy.allMatches(file.readAsStringSync())) {
              pending.add('${file.path}: ${match[0]}');
            }
          }
        }
        expect(pending.toSet(), isEmpty);
        _check(repo);
      },
    );

    test('both worker jobs and generated registrations are reported by file', () {
      // Isolate production scan coverage from the review of the probes
      // themselves. The preceding test checks the entire unmodified checkout.
      const di = '$_server/app/di.config.dart';
      const worker = '$_server/app/workers/expiry_worker.dart';
      final snapshot = _snapshot(
        omitTests: const {
          'packages/server/test/statement_search/a01_inventory_test.dart',
          'packages/server/test/statement_search/x06_engine_removal_pg_test.dart',
          'packages/server/test/domain/use_case/task_worker_schedule_test.dart',
        },
      );
      addTearDown(() => snapshot.deleteSync(recursive: true));
      final generated = File('${snapshot.path}/$di').readAsStringSync();
      _probe(
        {
          worker:
              'Future<int> sweep(CapabilityCellExpirySweepCase job) => job.runDue();\n',
        },
        snapshot: snapshot,
        violation: 'expiry_worker.dart',
      );
      _probe(
        {
          di: '$generated\nvoid register(dynamic gh, CapabilityTelemetryCase job) => gh.singleton<CapabilityTelemetryCase>(() => job);\n',
        },
        snapshot: snapshot,
        violation: 'di.config.dart',
      );
    });
  });

  test(
    'Tag-free V2 schema leaves no pending GraphQL removals in the inventory',
    () {
      final inventory = rows(contract('inventory'), 'rows');
      final pending = <String>[];
      for (final row in inventory) {
        if (row['owner'] != 'X05' || row['decision'] != 'remove') continue;
        final path = row['path']! as String;
        final symbol = row['symbol']! as String;
        final source = File('${repo.path}/$path');
        if (source.existsSync() && source.readAsStringSync().contains(symbol)) {
          pending.add('$path: $symbol');
        }
      }
      expect(pending, isEmpty);
      _check(repo);
    },
  );

  test(
    'Without retired capabilities, client removal inventory leaves only the shared schema for later',
    () {
      final rows = (contract('inventory')['rows']! as List).cast<Json>();
      final pending = <String>[];
      for (final row in rows) {
        final path = row['path']! as String;
        if (!path.startsWith('packages/client/') ||
            row['owner'] != 'X01' ||
            path == 'packages/client/lib/data/gql/schema.graphql') {
          continue;
        }
        if (row['decision'] == 'remove' ||
            (path.contains('/test/') || path.contains('/integration_test/')) &&
                row['decision'] != 'preserve') {
          pending.add('$path: ${row['symbol']}');
        }
      }
      expect(pending, isEmpty);
      _check(repo);
    },
  );
  tearDownAll(() => _scratch?.deleteSync(recursive: true));

  test(
    'the checked-in inventory passes and distinguishes unavailable web evidence',
    () {
      final report = _check(repo);
      final rehearsal = contract('rehearsal');
      final counts = rehearsal['rowCounts']! as Json;
      expect(counts.length, greaterThan(1));
      for (final row in counts.entries) {
        expect(row.key, isNotEmpty);
        expect(row.value, allOf(isA<int>(), greaterThan(0)), reason: row.key);
      }
      expect(rehearsal['status'], 'proposed');
      final web = rehearsal['webBuild']! as Json;
      expect(
        web.keys,
        containsAll([
          'clientVersion',
          'sourceCommit',
          'sha256',
          'sizeBytes',
          'location',
        ]),
      );
      if (web['status'] == 'unavailable') {
        final lines = report
            .split('\n')
            .where((line) => line.contains('webBuild'));
        expect(lines, contains(contains('unavailable')));
        expect(
          lines,
          isNot(
            contains(matches(RegExp(r'\bpass(ed)?\b', caseSensitive: false))),
          ),
        );
      } else {
        expect(web['status'], 'supplied');
        expect(web['clientVersion'], matches(r'^\d+\.\d+\.\d+'));
        expect(web['sourceCommit'], matches(r'^[a-f0-9]{9,40}$'));
        expect(web['sha256'], matches(r'^[a-f0-9]{64}$'));
        expect(web['sizeBytes'], allOf(isA<int>(), greaterThan(0)));
        expect(web['location'], isNot(startsWith(repo.path)));
      }
    },
  );

  test(
    'an operator build must have a valid digest and live outside the repository',
    () {
      for (final invalid in ['sha256', 'location']) {
        _reject('rehearsal', invalid, (doc) {
          doc['webBuild'] = {
            'status': 'supplied',
            'clientVersion': '7.87.2',
            'sourceCommit': _git(['rev-parse', 'HEAD']),
            'sizeBytes': 12345,
            'sha256': invalid == 'sha256' ? 'xyz' : 'a' * 64,
            'location': invalid == 'location'
                ? 'packages/client/web/baseline.zip'
                : 's3://operator/baseline.zip',
          };
        });
      }
    },
  );

  test(
    'unowned production consumers and uncovered GraphQL and MCP operations are named',
    () {
      const path = '$_server/domain/use_case/unowned_reader.dart';
      _probe({
        path: 'const source = "SELECT * FROM public.person_capability_event";',
      }, violation: 'unowned_reader.dart');
      const gql =
          '$_client/features/capability/data/gql/invite_prompt_states.graphql';
      _probe({
        gql:
            '${artifact(gql).readAsStringSync()}\nquery UnownedLabels { myPrivateLabelsForUser(subjectUserId: "Uaaaaaaaaaaaa") }\n',
      }, violation: 'UnownedLabels');
      // Register an actual second read tool in the map served by tools/list.
      const mcp = '$_controllers/mcp/mcp_people_reads.dart';
      const name = 'tentura_person_get';
      const extra = 'tentura_capability_probe';
      final source = artifact(mcp).readAsStringSync();
      final start = source.indexOf("    '$name': _readTool(");
      expect(start, isNonNegative);
      final end = source.indexOf("\n    'tentura_", start);
      expect(end, greaterThan(start));
      final registration = source
          .substring(start, end)
          .replaceFirst(name, extra);
      _probe({
        mcp: source.replaceRange(start, start, '$registration\n'),
      }, violation: extra);
    },
  );

  test(
    'historical SQL and room permissions are exempt but new capability SQL is not',
    () {
      const sql = 'SELECT * FROM public.person_capability_event';
      expect(
        artifact('$_migration/m0193.dart').readAsStringSync(),
        contains('public.person_capability_event'),
      );
      _probe({
        '$_client/features/beacon_threads/domain/room_probe.dart':
            "import 'room_host.dart';\nRoomCapabilities keep(RoomCapabilities room) => room;",
      });
      final next = (int.parse(_registered.last.substring(1)) + 1)
          .toString()
          .padLeft(4, '0');
      final registry = artifact(_registry)
          .readAsStringSync()
          .replaceFirst(
            "part '${_registered.last}.dart';",
            "part '${_registered.last}.dart';\npart 'm$next.dart';",
          )
          .replaceFirst(
            '  ${_registered.last},\n];',
            '  ${_registered.last},\n  m$next,\n];',
          );
      expect(registry, contains('  m$next,'));
      Map<String, String> addition(String query) => {
        _registry: registry,
        '$_migration/m$next.dart':
            "part of '_migrations.dart';\nfinal m$next = Migration('$next', ['$query']);",
      };
      _probe(addition('SELECT 1'));
      _probe(addition(sql), violation: 'm$next.dart');
    },
  );

  test(
    'every packet points to its local contract section and planned test entrypoint',
    () {
      final packets = contract('inventory')['packets']! as Json;
      expect(_owners, isNotEmpty);
      expect(packets.keys, unorderedEquals(_owners));
      for (final key in _owners) {
        final packet = packets[key]! as Json;
        final link = (packet['contract']! as String).split('#');
        expect(link, hasLength(2), reason: key);
        expect(link.last, isNotEmpty, reason: key);
        if (link.first == '$_plans/capability-alloy.md') {
          expect(link.last, 'packet-${key.toLowerCase()}', reason: key);
        }
        expect(
          artifact(link.first).readAsStringSync(),
          contains('id="${link.last}"'),
          reason: key,
        );
        final section = _plan.split('### $key ·').last.split('### ').first;
        final cmd = RegExp(
          r'scripts/run_tests.sh (server|client)-files (test/statement_search/\w+_test\.dart)',
        ).firstMatch(section);
        expect(cmd, isNotNull, reason: key);
        expect(packet['test'], 'packages/${cmd![1]}/${cmd[2]}', reason: key);
      }
    },
  );

  test(
    'every inventory category has traceable sources, decisions and packet owners',
    () {
      final inventory = contract('inventory');
      expect(inventory['version'], allOf(isA<int>(), greaterThan(0)));
      final entries = rows(inventory, 'rows');
      expect(entries.map((r) => r['category']), containsAll(_categories));
      final files = <String, String>{};
      for (final row in entries) {
        final path = row['path']! as String;
        final symbol = row['symbol']! as String;
        expect(symbol, isNotEmpty, reason: path);
        expect(row['decision'], isIn(['remove', 'preserve']), reason: path);
        expect(_owners, contains(row['owner']), reason: '$path#$symbol');
        if (row['hits'] == 0) {
          final scanned = (row['scannedPaths']! as List<Object?>)
              .cast<String>();
          expect(scanned, isNotEmpty, reason: path);
          expect(scanned, contains(path));
          for (final scan in scanned) {
            expect(scan, isNot(startsWith('/')));
            expect(scan.split('/'), isNot(contains('..')));
            expect(
              FileSystemEntity.typeSync('${repo.path}/$scan'),
              isNot(FileSystemEntityType.notFound),
            );
          }
        } else {
          final source = files.putIfAbsent(
            path,
            () => artifact(path).readAsStringSync(),
          );
          expect(source.contains(symbol), isTrue, reason: '$path#$symbol');
        }
      }
      expect(
        files.keys,
        containsAll([
          '$_graphql/query/query_person_friend_context.dart',
          '$_graphql/query/query_invite_seed_prompt.dart',
          '$_graphql/mutation/mutation_invite_seed_prompt.dart',
          '$_graphql/custom_types.dart',
          '$_controllers/mcp/mcp_knowledge_writes.dart',
          '$_client/data/gql/schema.graphql',
        ]),
      );
    },
  );

  test(
    'missing categories, stale source pointers and unknown owners identify the offending row',
    () {
      _reject(
        'inventory',
        'jobs',
        (doc) => rows(doc, 'rows').removeWhere((r) => r['category'] == 'jobs'),
      );
      for (final change in {
        'owner': 'Z99',
        'path': 'missing_reader.dart',
        'symbol': 'staleCapabilitySymbol',
      }.entries) {
        _reject('inventory', change.value, (doc) {
          rows(doc, 'rows').firstWhere(
            (r) => r['category'] == 'serverReaders',
          )[change.key] = change.value;
        });
      }
    },
  );

  test(
    'all fifty numbered panels resolve to the revalidated Flutter anchors',
    () {
      final inventory = contract('inventory');
      final review = inventory['revalidation']! as Json;
      _dated(review);
      expect(review['base'], '9baf17dbc');
      final panels = inventory['panels']! as Json;
      final gallery = artifact('$_plans/capability-ui.md').readAsLinesSync();
      final anchor = RegExp(r'packages/client/lib/[\w./-]+\.dart\b');
      // Include design notes and links outside the numbered table too.
      final anchors =
          anchor.allMatches(gallery.join('\n')).map((m) => m[0]!).toSet()
            ..forEach(artifact);
      final changed = (review['changedAnchors']! as List<Object?>)
          .cast<String>();
      expect(changed, everyElement(isIn(anchors)));
      if (shallowCiHistorySkip == null) {
        final landing = _landing('inventory');
        final start = _git([
          'log',
          '-1',
          '--format=%H',
          '--grep=^tentura-',
          if (landing.isNotEmpty) '$landing^',
        ]);
        expect(start, isNotEmpty);
        final commit = review['commit']! as String;
        // A later review may advance the snapshot, never predate this packet.
        _git(['merge-base', '--is-ancestor', start, commit]);
        _git(['merge-base', '--is-ancestor', commit, 'HEAD']);
        final diff = _git([
          'diff',
          '--name-only',
          '--no-renames',
          review['base']! as String,
          commit,
          '--',
          _client,
        ]).split('\n');
        expect(changed, unorderedEquals(diff.where(anchors.contains)));
      } else {
        stderr.writeln('UNAVAILABLE: gallery history: $shallowCiHistorySkip');
      }
      expect(
        panels.keys,
        unorderedEquals([for (var i = 1; i <= 50; i++) '$i'.padLeft(2, '0')]),
      );
      for (final number in panels.keys) {
        final panel = panels[number]! as Json;
        final owners = panel['owners']! as List<Object?>;
        expect(owners, isNotEmpty, reason: number);
        expect(owners, everyElement(isIn(_owners)), reason: number);
        final line = gallery.singleWhere(
          (line) => line.startsWith('| [$number ·'),
        );
        final paths = anchor.allMatches(line).map((m) => m[0]!);
        expect(paths, isNotEmpty, reason: number);
        expect(panel['anchors'], unorderedEquals(paths), reason: number);
      }
      _reject(
        'inventory',
        'panel 37',
        (doc) => (doc['panels']! as Json).remove('37'),
      );
      _reject('inventory', 'panel 42', (doc) {
        ((doc['panels']! as Json)['42']! as Json)['anchors'] = [
          '$_client/absent.dart',
        ];
      });
    },
  );

  test(
    'dated migration and MCP baselines identify the registered landing snapshot',
    () {
      final baselines = contract('baselines');
      final migrations = baselines['migrations']! as Json;
      final mcp = baselines['mcpCoverage']! as Json;
      _dated(migrations);
      _dated(mcp);
      final head = migrations['head']! as String;
      expect(_registered, contains(head));
      final recorded = _registered.take(_registered.indexOf(head) + 1).toList();
      expect(migrations['registered'], recorded);
      if (shallowCiHistorySkip == null) {
        final landing = _landing('baselines');
        final atLanding = landing.isEmpty
            ? _registered
            : _migrationIds(_git(['show', '$landing:$_registry']));
        expect(head, atLanding.last);
        expect(recorded, atLanding);
      } else {
        stderr.writeln('UNAVAILABLE: landing history: $shallowCiHistorySkip');
      }
      final file = artifact(_coverage);
      expect(
        mcp['version'],
        (jsonDecode(file.readAsStringSync()) as Json)['version'],
      );
      expect(mcp['sha256'], _digest(file));
      _reject(
        'baselines',
        'm9999',
        (doc) => (doc['migrations']! as Json)['head'] = 'm9999',
      );
    },
  );

  _contractTests();
  _selectionTests();
}

void _contractTests() {
  test(
    'versioned examples assign operations, IDs, pages, typed errors, Activity, model and rollout cases to packets',
    () {
      final contracts = contract('contracts');
      expect(contracts['generateFromUnreviewedPrompts'], isFalse);
      expect(
        contracts['generationPolicy'],
        matches(
          RegExp(
            r'\bno code may be generated from unreviewed prompts\b',
            caseSensitive: false,
          ),
        ),
        reason:
            'Publish the generation restriction in the contract for downstream owners',
      );
      final examples = contracts['examples']! as Json;
      Json example(String name) {
        final record = examples[name]! as Json;
        _versioned(record);
        return record['example']! as Json;
      }

      final operation = example('operations');
      // The example names a recorded operation and agrees with its status.
      final recorded =
          rows(
                contract('operations'),
                'fixtures',
              )
              .map(operationFixture)
              .singleWhere((r) => r['name'] == 'statementSubmit');
      expect(operation['name'], recorded['name']);
      expect(operation['status'], recorded['status']);
      expect(operation['status'], 'current');
      final ids = example('ids');
      expect(ids.keys, containsAll(['statement', 'revision']));
      expect(
        ids.values,
        everyElement(isA<String>().having((v) => v.trim(), 'ID', isNotEmpty)),
      );
      final pages = example('pagination');
      final first = pages['first']! as Json;
      final last = pages['last']! as Json;
      expect(first['cursor'], isNull);
      expect(
        first['nextCursor'],
        isA<String>().having((v) => v, 'cursor', isNotEmpty),
      );
      expect(last['cursor'], first['nextCursor']);
      expect(last, containsPair('nextCursor', isNull));
      expect(
        example('errors')['code'],
        isA<String>().having((v) => v, 'code', isNotEmpty),
      );
      expect(
        example('activity')['kinds'],
        containsAll(['review', 'authorResponseNote', 'feedbackPrompt']),
      );
      final states = example('model')['states'];
      expect(states, containsAll(['disabled', 'ready']));
      expect(states, anyOf(contains('degraded'), contains('unavailable')));
      final rollout = example('rollout');
      expect(rollout['migratedStatements'], 0);
      expect(rollout['minimumClientVersion'], isNotEmpty);
      _reject(
        'contracts',
        'examples.pagination',
        (doc) => (doc['examples']! as Json).remove('pagination'),
      );
      _reject(
        'contracts',
        'examples.activity',
        (doc) =>
            ((doc['examples']! as Json)['activity']! as Json).remove('version'),
      );
      _reject(
        'contracts',
        'Z99',
        (doc) =>
            ((doc['examples']! as Json)['model']! as Json)['owner'] = 'Z99',
      );
    },
  );

  test(
    'only reviewed, version-matched operations with a real replay path are current',
    () {
      final manifest = rows(contract('operations'), 'fixtures');
      final paths = <String>{};
      final current = <String>[];
      final planned = <String>[];
      for (final entry in manifest) {
        final path = '$contractDir/${entry['file']}';
        expect(paths.add(path), isTrue, reason: path);
        final fixture = operationFixture(entry);
        _versioned(fixture);
        final name = fixture['name']! as String;
        expect(fixture['request'], isNotEmpty, reason: name);
        expect(fixture['responseShape'], isNotEmpty, reason: name);
        expect(fixture['status'], isIn(['planned', 'current']));
        // The PG suite verifies execution, not just the presence of a
        // declaration. The inventory remains runnable without PostgreSQL.
        artifact(entry['replayTest']! as String);
        if (fixture['status'] == 'current') {
          current.add(name);
        } else {
          planned.add(name);
        }
      }
      expect(current, unorderedEquals(liveReplays.keys));
      expect(planned, unorderedEquals(plannedOperationNames()));
      final schema = artifact(
        '$_client/data/gql/schema.graphql',
      ).readAsStringSync();
      final liveFields = RegExp(
        r'^  (\w+)\s*[:(]',
        multiLine: true,
      ).allMatches(schema).map((match) => match[1]!.toLowerCase()).toSet();
      expect(liveFields, contains('fieldsearch'));
      expect(
        liveFields,
        contains('statementsubmit'),
        reason: 'A current operation must be in the client schema',
      );
      // The planned example had version 1 and no document to run.
      final submission = liveOperation('statementSubmit');
      expect(submission['version'], greaterThan(1));
      expect(
        (submission['request']! as Json)['query'],
        contains('statementSubmit'),
      );
      expect(
        submission['responseShape'],
        containsPair('receipt', 'submitted'),
      );
      for (final name in planned) {
        expect(name.trim(), isNotEmpty);
        expect(
          liveFields,
          isNot(contains(name.toLowerCase())),
          reason: '$name is already a live schema field',
        );
      }
      final files = Directory('${repo.path}/$contractDir/operations')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'));
      expect(
        paths,
        unorderedEquals(
          files.map((f) => f.path.substring(repo.path.length + 1)),
        ),
      );
      for (final name in liveReplays.keys) {
        final entry = manifest.singleWhere((r) => r['name'] == name);
        final path = '$contractDir/${entry['file']}';
        final fixture = liveOperation(name);
        final request = fixture['request']! as Json;
        if (name == 'tools/list') {
          request['method'] = 'tools/changed';
        } else if (name == 'WebSocketSignIn') {
          request['intent'] = 'changed';
        } else {
          request['query'] = '${request['query']} # unreviewed';
        }
        _probe({path: jsonEncode(fixture)}, violation: path.split('/').last);
      }
      _reject('operations', 'missing_replay_test.dart', (doc) {
        rows(doc, 'fixtures').first['replayTest'] =
            'packages/server/test/missing_replay_test.dart';
      });
      _reject('operations', 'nonexistent transport replay', (doc) {
        rows(doc, 'fixtures').singleWhere(
          (r) => r['name'] == 'FieldSearch',
        )['replayName'] = 'nonexistent transport replay';
      });
      _reject('operations', 'FieldSearch', (doc) {
        final row = rows(
          doc,
          'fixtures',
        ).singleWhere((r) => r['name'] == 'FieldSearch');
        row['version'] = (row['version']! as int) + 1;
      });
    },
  );

  test(
    'frozen documents preserve the actual client selections including imported fragments',
    () {
      String normalized(String query) => query
          .replaceAll(RegExp(r'#[^\n]*'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      for (final name in clientDocuments.keys) {
        final request = liveOperation(name)['request']! as Json;
        expect(
          normalized(request['query']! as String),
          normalized(clientDocument(name)),
          reason: name,
        );
      }
    },
  );

  test(
    'pilot, abuse, retention, speed, memory, quality and SQL limits remain proposals with units',
    () {
      final policy = contract('policy');
      for (final key in [..._limits, 'moderationOwner']) {
        final entry = policy[key]! as Json;
        expect(entry['status'], 'proposed', reason: key);
        expect(
          entry['review'],
          'owner review required before release',
          reason: key,
        );
        if (key == 'moderationOwner') {
          expect(
            entry['role'],
            isA<String>().having((v) => v.trim(), 'role', isNotEmpty),
          );
        } else {
          expect(entry['value'], isA<num>(), reason: key);
          expect(
            entry['unit'],
            isA<String>().having((v) => v.trim(), 'unit', isNotEmpty),
            reason: key,
          );
        }
      }
      _reject('policy', 'pilotAccounts', (doc) => doc.remove('pilotAccounts'));
      _reject(
        'policy',
        'cooldown',
        (doc) => (doc['cooldown']! as Json)['value'] = 'seven',
      );
      _reject(
        'policy',
        'sqlBudget',
        (doc) => (doc['sqlBudget']! as Json).remove('unit'),
      );
      _reject(
        'policy',
        'encoderRss',
        (doc) => (doc['encoderRss']! as Json)['status'] = 'approved',
      );
    },
  );

  test(
    'receipts and retries reveal no delivery or decision except an intentional return note',
    () {
      Json submission(Json doc) =>
          (doc['submission']! as Json)['cases']! as Json;
      final doc = contract('contracts');
      final record = doc['submission']! as Json;
      _versioned(record);
      expect(record['decisionExceptions'], ['intentionalReturnNote']);
      final cases = submission(doc);
      expect(
        cases.keys,
        unorderedEquals([
          'visible',
          'invisible',
          'blocked',
          'silentlyDeclined',
          'undecided',
        ]),
      );
      // No subject state, including visible, defines the public contract.
      // A successful submission may omit errorCode; null also means no error.
      final baseline = record['baseline']! as Json;
      expect(baseline['receipt'], isNotEmpty);
      expect(baseline['retry'], isNotEmpty);
      final policy = contract('policy');
      final cooldown = (policy['cooldown']! as Json)['value']! as num;
      final expiry = (policy['pendingExpiry']! as Json)['value']! as num;
      expect(baseline['cooldownDays'], cooldown);
      expect(baseline['expiryDays'], expiry);
      Json publicResponse(Json value) => {'errorCode': null, ...value};
      for (final entry in cases.entries) {
        expect(
          publicResponse(entry.value! as Json),
          publicResponse(baseline),
          reason: entry.key,
        );
      }
      for (final change in {
        'errorCode': 'unexpected_subject_disclosure',
        'cooldownDays': cooldown + 1,
        'expiryDays': expiry + 1,
        'receipt': 'hidden',
        'retry': 'declined',
      }.entries) {
        _reject(
          'contracts',
          'submission.cases.blocked',
          (copy) =>
              (submission(copy)['blocked']! as Json)[change.key] = change.value,
        );
      }
    },
  );
}

void _selectionTests() {
  test(
    'an explicit file selection filtered to zero fails before launching Dart',
    () {
      // Test the profile's own empty-selection path. Timing-only libraries
      // are removed before invoking the cleanup wrapper, so no nested run.
      // The Python runner test covers the other path (Dart exit 79).
      final temp = Directory.systemTemp.createTempSync('empty-server-files-');
      addTearDown(() => temp.deleteSync(recursive: true));
      Directory('${temp.path}/scripts').createSync();
      for (final script in ['run_tests.sh', 'test_tags.py']) {
        artifact('scripts/$script').copySync('${temp.path}/scripts/$script');
      }
      final canary = File('${temp.path}/packages/server/$_canary');
      canary.parent.createSync(recursive: true);
      canary.writeAsStringSync(
        artifact('packages/server/$_canary').readAsStringSync().replaceFirst(
          "['toolchain']",
          "['toolchain', 'timing']",
        ),
      );
      final result = Process.runSync('bash', [
        'scripts/run_tests.sh',
        'server-files',
        _canary,
      ], workingDirectory: temp.path);
      final output = '${result.stdout}\n${result.stderr}';
      expect(output, contains(_canary));
      expect(output, isNot(contains('[run-tests] dart test ')));
      expect(
        output,
        contains('ALLOY_EVIDENCE component=server-files executed=0'),
      );
      expect(result.exitCode, isNot(0), reason: output);
    },
  );

  test(
    'explicit selection includes the SDK canary and ordinary unit and CI shards exclude toolchain suites',
    () {
      List<String> commands(List<String> args) {
        final result = Process.runSync('bash', [
          'scripts/run_tests.sh',
          '--dry-run',
          '-j',
          '2',
          ...args,
        ], workingDirectory: repo.path);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        final lines = '${result.stdout}\n${result.stderr}'
            .split('\n')
            .where((l) => l.startsWith('[run-tests] dart test '))
            .toList();
        expect(lines, isNotEmpty, reason: '$args');
        return lines;
      }

      expect(
        artifact('packages/server/$_canary').readAsStringSync(),
        startsWith("@Tags(['toolchain'])\nlibrary;"),
      );
      final explicit = commands(['server-files', _canary]).single;
      expect(explicit, contains(_canary));
      expect(explicit.replaceAll(_canary, ''), isNot(contains('toolchain')));
      final ordinary = commands(['server-unit']);
      expect(ordinary, isNot(contains(contains(_canary))));
      expect(ordinary, everyElement(contains('toolchain')));
      final pipeline = artifact(
        '.github/workflows/pipeline.yml',
      ).readAsStringSync().replaceAll('\\\n', ' ');
      for (final shard in ['server', 'pg']) {
        final block = pipeline
            .split('                $shard)\n')
            .last
            .split('                ;;')
            .first;
        final runs = block
            .split('\n')
            .where(
              (line) =>
                  line.contains('dart test ') &&
                  !line.trimLeft().startsWith('#'),
            );
        expect(runs, isNotEmpty, reason: shard);
        for (final run in runs) {
          expect(run, isNot(contains(_canary)));
          // Dedicated PG replays have literal file lists, not shard discovery.
          if (run.contains('_test.dart') &&
              !run.contains(r'$pg_files') &&
              !run.contains(r'$multi_files')) {
            continue;
          }
          expect(
            run,
            matches(r'--exclude-tags[ =][^\s]*\btoolchain\b'),
            reason: run,
          );
        }
      }
    },
  );
}
