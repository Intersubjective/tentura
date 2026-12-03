// Use the test runner's parser for the effective path and tag selections.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_core/src/runner/configuration.dart';
import 'package:yaml/yaml.dart';

typedef _Invocation = ({String poolSize, List<String> args});

bool _accepts(Configuration config, Set<String> tags) =>
    config.includeTags.evaluate(tags.contains) &&
    !config.excludeTags.evaluate(tags.contains);

Future<void> expectExcludedFromDefaultCi() async {
  final config = Configuration.load('dart_test.yaml');
  final workflow =
      loadYaml(
            File('../../.github/workflows/pipeline.yml').readAsStringSync(),
          )
          as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;
  final scripts = (jobs['test-shards'] as YamlMap)['steps'] as YamlList;
  final planner = ((jobs['changes'] as YamlMap)['steps'] as YamlList)
      .whereType<YamlMap>()
      .singleWhere((step) => step['id'] == 'plan');
  final pgShards = int.parse('${(planner['env'] as YamlMap)['PG_SHARDS']}');
  final temp = Directory.systemTemp.createTempSync('lock_gate_ci.');
  addTearDown(() => temp.deleteSync(recursive: true));

  // The actual selectors see current lock-gate file paths and annotations.
  // Generate bundles in a temporary workspace so the shared test tree stays
  // untouched. The control files keep the normal test selections populated.
  final server = p.join(temp.path, 'packages/server');
  Directory(p.join(server, 'test')).createSync(recursive: true);
  File('../../pubspec.yaml').copySync(p.join(temp.path, 'pubspec.yaml'));
  File('pubspec.yaml').copySync(p.join(server, 'pubspec.yaml'));
  Link(
    p.join(temp.path, 'scripts'),
  ).createSync(Directory('../../scripts').absolute.path);
  Directory(p.join(server, 'lib/domain/use_case')).createSync(recursive: true);
  for (final (name, header) in const [
    ('server', ''),
    ('pg', "@Tags(['pg'])\nlibrary;\n"),
    ('multi', "@Tags(['pg', 'multi-connection'])\nlibrary;\n"),
    ('repo_files', "@Tags(['repo-files'])\nlibrary;\n"),
  ]) {
    File(p.join(server, 'test/${name}_test.dart')).writeAsStringSync(
      "${header}import 'package:test/test.dart';\nvoid main() {}\n",
    );
  }
  final sourcePaths = Directory('tool/lock_gate')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('_test.dart'));
  final suites = {
    for (final file in sourcePaths) file.path: _stageSuite(server, file),
  };
  expect(suites.length, greaterThanOrEqualTo(2));

  final serverBranch = _branch(scripts, 'server');
  final serverRuns = await _capture(temp.path, serverBranch);
  final pgBranch = _branch(scripts, 'pg');
  final pgRuns = [
    for (var shard = 1; shard <= pgShards; shard++)
      ...await _capture(temp.path, pgBranch, shard: '$shard/$pgShards'),
  ];
  Configuration effective(_Invocation run) =>
      config.merge(Configuration.parse(run.args));

  // Identify the three documented test selections by their behavior on
  // control tags. The exclusions below use the captured CI arguments only.
  expect(
    serverRuns
        .map(effective)
        .where(
          (selection) =>
              _accepts(selection, {}) &&
              !_accepts(selection, {'pg'}) &&
              !_accepts(selection, {'toolchain'}) &&
              !_accepts(selection, {'web-build'}),
        ),
    isNotEmpty,
    reason: 'The server workflow must emit the default server selection',
  );
  final poolOne = pgRuns.where((run) => run.poolSize == '1').map(effective);
  expect(poolOne, hasLength(pgShards));
  for (final selection in poolOne) {
    expect(_accepts(selection, {'pg'}), isTrue);
    expect(_accepts(selection, {}), isFalse);
    expect(_accepts(selection, {'pg', 'mr'}), isFalse);
    expect(_accepts(selection, {'pg', 'multi-connection'}), isFalse);
  }
  final multiConnection = pgRuns
      .map(effective)
      .where(
        (selection) =>
            !_accepts(selection, {'pg'}) &&
            _accepts(selection, {'pg', 'multi-connection'}),
      );
  expect(
    multiConnection,
    isNotEmpty,
    reason: 'Capture the multi-connection invocation',
  );
  for (final selection in multiConnection) {
    expect(selection.concurrency, 1);
    expect(_accepts(selection, {'pg', 'multi-connection', 'mr'}), isFalse);
  }

  final repoFileRuns = [
    ...await _capture(temp.path, serverBranch, serverMode: 'repo-files'),
    for (var shard = 1; shard <= pgShards; shard++)
      ...await _capture(
        temp.path,
        pgBranch,
        shard: '$shard/$pgShards',
        serverMode: 'repo-files',
      ),
  ];
  for (final run in [...serverRuns, ...pgRuns, ...repoFileRuns]) {
    final selectionConfig = effective(run);
    for (final MapEntry(key: path, value: tags) in suites.entries) {
      if (!_accepts(selectionConfig, tags)) continue;
      final suite = p.normalize(p.join(server, path));
      for (final selected in selectionConfig.testSelections.keys) {
        final selection = p.normalize(p.join(server, selected));
        expect(
          selection == suite ||
              p.isWithin(selection, suite) ||
              _bundleContains(selection, suite),
          isFalse,
          reason: 'dart test ${run.args.take(12).join(' ')} selects $path',
        );
      }
    }
  }
}

Set<String> _stageSuite(String server, File file) {
  final destination = p.join(server, file.path);
  File(destination).parent.createSync(recursive: true);
  file.copySync(destination);
  final annotation = RegExp(
    r'@Tags\s*\(\s*\[([^\]]*)\]',
  ).firstMatch(file.readAsStringSync());
  expect(annotation, isNotNull, reason: '${file.path} needs suite-level tags');
  final tags = RegExp(
    '''['"]([^'"]+)['"]''',
  ).allMatches(annotation![1]!).map((match) => match[1]!).toSet();
  expect(tags, contains('lock-gate'), reason: file.path);
  return tags;
}

bool _bundleContains(String selection, String suite) {
  if (!selection.endsWith('_test.dart') || !File(selection).existsSync()) {
    return false;
  }
  final imports = RegExp(
    '''^import ['"]([^'"]+)['"]''',
    multiLine: true,
  ).allMatches(File(selection).readAsStringSync());
  return imports.any(
    (match) => p.normalize(p.join(p.dirname(selection), match[1])) == suite,
  );
}

String _branch(YamlList steps, String name) {
  final pattern = RegExp(
    '^ +$name\\)\\s*\n([\\s\\S]*?)^ +;;\\s*\$',
    multiLine: true,
  );
  return steps
      .whereType<YamlMap>()
      .expand((step) => pattern.allMatches(step['run'] as String? ?? ''))
      .single[1]!;
}

Future<List<_Invocation>> _capture(
  String root,
  String branch, {
  String shard = '1/1',
  String serverMode = 'full',
}) async {
  final result = await Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '10s',
      'bash',
      '-c',
      r'''
set -euo pipefail
unset TENTURA_TEST_PG_POOL_SIZE
reports=/dev/null
allow_empty() { "$@"; }
bash() {
  if [[ "$1" == *check-analysis.sh ]]; then return 0; fi
  command bash "$@"
}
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
    ],
    workingDirectory: root,
    environment: {
      'SERVER_MODE': serverMode,
      'SHARD': shard,
      'SHARD_NAME': 'pg-probe',
      'PYTHONDONTWRITEBYTECODE': '1',
    },
    stdoutEncoding: utf8,
  );
  expect(result.exitCode, 0, reason: '${result.stderr}');
  final fields = (result.stdout as String).split('\x00');
  expect(fields.removeLast(), isEmpty);
  final calls = <_Invocation>[];
  for (var i = 0; i < fields.length;) {
    final poolSize = fields[i++];
    final count = int.parse(fields[i++]);
    calls.add((poolSize: poolSize, args: fields.sublist(i, i + count)));
    i += count;
  }
  return calls;
}
