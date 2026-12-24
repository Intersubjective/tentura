@Tags(['repo-files'])
library;

// Use the same argument and tag-expression parsers as dart test.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:boolean_selector/boolean_selector.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

const _ownerScope =
    'test/data/repository/constellation_field_first_seen_owner_scope_pg_test.dart';
const _deferred =
    'test/data/repository/constellation_field_deferred_sightings_pg_test.dart';
// The CI selector searches files for quoted tag literals.
const _multiConnection =
    'multi'
    '-connection';

final _testArgs = ArgParser()
  ..addMultiOption('tags', aliases: ['tag'], abbr: 't')
  ..addMultiOption('exclude-tags', aliases: ['exclude-tag'], abbr: 'x')
  ..addMultiOption('file-reporter')
  ..addOption('reporter', abbr: 'r')
  ..addOption('concurrency', abbr: 'j');

typedef _Run = ({String shard, String poolSize, ArgResults args});

void main() {
  late List<_Run> runs;
  group('full PostgreSQL CI coverage for Field first-seen writes', () {
    setUpAll(() async => runs = await _capturePgRuns());

    test('runs owner-scoped first-seen writes on exactly one shard', () {
      _expectSingleRun(runs, _ownerScope, _fileTags(_ownerScope));
    });

    test('runs deferred sightings once, serially with the normal pool', () {
      final tags = _fileTags(_deferred);
      expect(tags, contains(_multiConnection));
      final run = _expectSingleRun(runs, _deferred, tags);
      expect(run.poolSize, isNot('1'), reason: 'shard ${run.shard}');
      expect(run.args.option('concurrency'), '1', reason: 'shard ${run.shard}');
    });
  });
}

Set<String> _fileTags(String path) {
  final source = File(path).readAsStringSync();
  final declaration = RegExp(r'@Tags\s*\(\s*\[([^\]]*)\]').firstMatch(source);
  expect(declaration, isNotNull, reason: '$path must declare its suite tags');
  return RegExp(
    """['"]([^'"]+)['"]""",
  ).allMatches(declaration![1]!).map((match) => match[1]!).toSet();
}

_Run _expectSingleRun(List<_Run> runs, String path, Set<String> tags) {
  final selected = runs.where((run) {
    final args = run.args;
    final paths = args.rest;
    final fileUri = File(path).absolute.uri;
    final selectedPath =
        paths.isEmpty ||
        paths.any((candidate) {
          final entry = FileSystemEntity.typeSync(candidate);
          return entry == FileSystemEntityType.directory
              ? fileUri.toString().startsWith(
                  Directory(candidate).absolute.uri.toString(),
                )
              : File(candidate).absolute.uri == fileUri;
        });
    return selectedPath &&
        args
            .multiOption('tags')
            .every(
              (selector) =>
                  BooleanSelector.parse(selector).evaluate(tags.contains),
            ) &&
        !args
            .multiOption('exclude-tags')
            .any(
              (selector) =>
                  BooleanSelector.parse(selector).evaluate(tags.contains),
            );
  }).toList();
  expect(
    selected.map((run) => run.shard),
    hasLength(1),
    reason:
        '$path (tags: ${tags.join(', ')}) must be selected by exactly one '
        'dart test invocation in the full PostgreSQL matrix.',
  );
  return selected.single;
}

Future<List<_Run>> _capturePgRuns() async {
  const root = '../..';
  final workflow =
      loadYaml(
            File('$root/.github/workflows/pipeline.yml').readAsStringSync(),
          )
          as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;
  final changes = jobs['changes'] as YamlMap;
  final planner = (changes['steps'] as YamlList)
      .whereType<YamlMap>()
      .singleWhere((step) => step['id'] == 'plan');
  final plannerEnv = planner['env'] as YamlMap;
  final matrix = await _bash(
    planner['run'] as String,
    workingDirectory: root,
    environment: {
      'SERVER': 'full',
      'CLIENT': 'skip',
      'RUN_PG': 'true',
      'WEB': 'false',
      'DEPLOY': 'false',
      'SERVER_CHANGED': 'true',
      'PG_SHARDS': '${plannerEnv['PG_SHARDS']}',
      'GITHUB_OUTPUT': '/dev/null',
    },
  );
  final entries =
      jsonDecode(
            const LineSplitter()
                .convert(matrix)
                .singleWhere((line) => line.startsWith('shards='))
                .substring('shards='.length),
          )
          as List<dynamic>;
  final pgShards = entries.cast<Map<String, dynamic>>().where(
    (entry) => (entry['target'] as String).startsWith('pg-'),
  );
  expect(pgShards, isNotEmpty);

  final branchPattern = RegExp(
    r'^ +pg\)\s*\n([\s\S]*?)^ +;;\s*$',
    multiLine: true,
  );
  final testShards = jobs['test-shards'] as YamlMap;
  final branches = [
    for (final step in (testShards['steps'] as YamlList).whereType<YamlMap>())
      for (final match in branchPattern.allMatches(
        step['run'] as String? ?? '',
      ))
        match[1]!,
  ];
  expect(
    branches,
    isNotEmpty,
    reason: 'Expected a PostgreSQL workflow branch.',
  );

  // Replay CI's shell and its real file selector. The shim records the final
  // argv and effective pool setting without opening a database or running Dart.
  return [
    for (final shard in pgShards)
      for (final branch in branches)
        ...await _captureShard(root, shard, branch),
  ];
}

Future<List<_Run>> _captureShard(
  String root,
  Map<String, dynamic> shard,
  String branch,
) async {
  final output = await _bash(
    r'''
set -euo pipefail
unset TENTURA_TEST_PG_POOL_SIZE
reports=/app/test-reports
allow_empty() { "$@"; }
# The shard that runs the consent browser test installs a browser first; the
# replay records argv only, so it must not touch apt or npm (root in CI: slow
# past the timeout; non-root locally: fails).
apt-get() { return 0; }
npm() { return 0; }
dart() {
  case "$1" in
    run) return 0 ;;
    test)
      shift
      printf '%s\0' "${TENTURA_TEST_PG_POOL_SIZE-}" "$#" "$@"
      ;;
    *) return 1 ;;
  esac
}
''' +
        branch,
    workingDirectory: root,
    environment: {
      'SERVER_MODE': 'full',
      'SHARD': shard['shard'] as String,
      'SHARD_NAME': shard['target'] as String,
    },
  );
  final fields = output.split('\x00');
  expect(fields.removeLast(), isEmpty);
  final runs = <_Run>[];
  for (var i = 0; i < fields.length;) {
    final poolSize = fields[i++];
    final argc = int.parse(fields[i++]);
    runs.add((
      shard: shard['target'] as String,
      poolSize: poolSize,
      args: _testArgs.parse(fields.sublist(i, i + argc)),
    ));
    i += argc;
  }
  return runs;
}

Future<String> _bash(
  String script, {
  required String workingDirectory,
  required Map<String, String> environment,
}) async {
  final result = await Process.run(
    'timeout',
    ['--kill-after=2s', '10s', 'bash', '-c', script],
    workingDirectory: workingDirectory,
    environment: environment,
  );
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return result.stdout as String;
}
