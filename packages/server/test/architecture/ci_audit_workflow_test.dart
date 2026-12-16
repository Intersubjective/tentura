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

final _root = Directory.current.parent.parent.uri;
final _server = _root.resolve('packages/server/');
final _client = _root.resolve('packages/client/');

final _testArgs = ArgParser()
  ..addMultiOption('tags', aliases: const ['tag'], abbr: 't')
  ..addMultiOption('exclude-tags', aliases: const ['exclude-tag'], abbr: 'x')
  ..addMultiOption('file-reporter')
  ..addMultiOption('dart-define', splitCommas: false)
  ..addMultiOption('dart-define-from-file', splitCommas: false)
  ..addOption('reporter', abbr: 'r')
  ..addOption('platform', abbr: 'p')
  ..addOption('concurrency', abbr: 'j')
  ..addFlag('pub')
  ..addFlag('coverage');

typedef _Command = ({Uri cwd, String tool, List<String> argv});
typedef _Suite = ({String path, Uri uri, Set<String> tags});
typedef _TestRun = ({Uri cwd, ArgResults args});

void main() {
  test('the audit runs once daily or on demand and always checks out main', () {
    final audit = _workflow('ci-audit.yml');
    final events = audit['on'] as YamlMap;
    final schedule = events['schedule'] as YamlList;
    expect(schedule, hasLength(1));
    expect(
      (schedule.single as YamlMap)['cron'],
      matches(r'^(?:[0-5]?\d)\s+(?:[01]?\d|2[0-3])\s+\*\s+\*\s+\*$'),
    );
    expect(events, contains('workflow_dispatch'));
    final checkouts = [
      for (final job in _jobs(audit))
        for (final step in _steps(job))
          if ('${step['uses']}'.startsWith('actions/checkout@')) step,
    ];
    expect(checkouts, isNotEmpty);
    for (final step in checkouts) {
      expect((step['with'] as YamlMap?)?['ref'], 'main');
    }
  });

  test('the audit migrates before running every routine MeritRank suite '
      'exactly once and serially', () async {
    final commands = await _auditCommands('dart', job: 'server-mr');
    final firstTest = commands.indexWhere(_isTest);
    final migration = commands.indexWhere(
      (command) =>
          command.tool == 'dart' &&
          command.argv.firstOrNull == 'run' &&
          command.argv
              .skip(1)
              .any(
                (arg) =>
                    command.cwd.resolve(arg) ==
                    _server.resolve('bin/utils/run_migrations_once.dart'),
              ),
    );
    expect(firstTest, isNonNegative, reason: 'No server test invocation');
    expect(migration, isNonNegative, reason: 'No server migration invocation');
    expect(
      migration,
      lessThan(firstTest),
      reason: 'Migrate the server database before the first dart test.',
    );

    final runs = _testRuns(commands);
    final suites = _suites(_server).where(_routineMeritRank).toList();
    expect(suites, isNotEmpty);
    for (final suite in suites) {
      final run = _expectOne(runs, suite);
      expect(run.args.option('concurrency'), '1', reason: suite.path);
    }
  });

  test('the audit selects each client PostgreSQL suite exactly once '
      'without excluding pg', () async {
    final runs = _testRuns(await _auditCommands('flutter', job: 'client-pg'));
    expect(runs, isNotEmpty);
    for (final run in runs) {
      expect(run.args.multiOption('exclude-tags'), isNot(contains('pg')));
    }
    final suites = _suites(_client).where((suite) => suite.tags.contains('pg'));
    expect(suites, isNotEmpty);
    for (final suite in suites) {
      _expectOne(runs, suite);
    }
  });

  test(
    'the server audit does not select non-MeritRank, perf, or load suites',
    () async {
      final runs = _testRuns(await _auditCommands('dart', job: 'server-mr'));
      expect(runs, isNotEmpty);
      for (final suite in _suites(
        _server,
      ).where((suite) => !_routineMeritRank(suite))) {
        expect(_selecting(runs, suite), isEmpty, reason: suite.path);
      }
    },
  );

  test(
    'the client audit does not select tests outside its PostgreSQL coverage',
    () async {
      final runs = _testRuns(
        await _auditCommands('flutter', job: 'client-pg'),
      );
      expect(runs, isNotEmpty);
      for (final suite in _suites(
        _client,
      ).where((suite) => !suite.tags.contains('pg'))) {
        expect(_selecting(runs, suite), isEmpty, reason: suite.path);
      }
    },
  );

  for (final (tool, package) in [('dart', _server), ('flutter', _client)]) {
    test('the timing audit runs every $tool suite that declares the timing '
        'tag exactly once, serially, only its timing tests, and browser-only '
        'suites in Chrome', () async {
      final commands = await _auditCommands(tool, job: 'timing-sweep');
      if (tool == 'dart') {
        final migration = commands.indexWhere(
          (command) =>
              command.argv.firstOrNull == 'run' &&
              command.argv.any(
                (arg) => arg.endsWith('run_migrations_once.dart'),
              ),
        );
        expect(migration, lessThan(commands.indexWhere(_isTest)));
      }
      // Suite -> the platform of every run that lists it (null: the VM).
      final platforms = <String, List<String?>>{};
      for (final run in _testRuns(commands)) {
        expect(run.args.option('concurrency'), '1');
        expect(run.args.multiOption('tags'), ['timing']);
        if (tool == 'dart') {
          expect(
            run.args.multiOption('exclude-tags'),
            containsAll(['perf', 'load']),
          );
        }
        for (final path in run.args.rest) {
          platforms
              .putIfAbsent(run.cwd.resolve(path).toString(), () => [])
              .add(run.args.option('platform'));
        }
      }
      final suites = await _timingSuites(package);
      expect(suites, isNotEmpty);
      for (final MapEntry(key: suite, value: browserOnly) in suites.entries) {
        // A browser-only suite on the VM is skipped, not run.
        expect(
          platforms[suite.toString()],
          [if (browserOnly) 'chrome' else null],
          reason: suite.path,
        );
      }
      expect(platforms.keys.toSet(), {
        for (final suite in suites.keys) suite.toString(),
      });
    });
  }

  test('the documented security and visibility suites remain required '
      'on exactly one full Pipeline PostgreSQL shard', () async {
    final docs = _ciDocs();
    expect(
      docs,
      matches(
        RegExp(
          r'\brequired\b[^.!?]*\bpipeline\b|'
          r'\bpipeline\b[^.!?]*\brequired\b',
          caseSensitive: false,
        ),
      ),
      reason: 'The runbook must identify the required Pipeline coverage.',
    );
    const requiredSuites = {
      'test/perf/attention_feed_visibility_equivalence_pg_test.dart',
      'test/data/repository/constellation_field_first_seen_owner_scope_pg_test.dart',
      'test/data/repository/constellation_field_deferred_sightings_pg_test.dart',
    };
    final listedSuites = _suiteLists(
      docs,
    ).where((paths) => paths.containsAll(requiredSuites)).toList();
    expect(
      listedSuites,
      isNotEmpty,
      reason:
          'List the three required security and visibility suites together.',
    );
    final paths = listedSuites.first;
    final runs = await _pipelinePgRuns();
    final suites = {for (final suite in _suites(_server)) suite.path: suite};
    for (final path in paths) {
      expect(
        suites,
        contains(path),
        reason: 'Documented server test must exist',
      );
      final suite = suites[path]!;
      expect(suite.tags, contains('mr'), reason: path);
      _expectOne(runs, suite);
    }
  });

  test(
    'the CI runbook explains the audit schedule, suites, and daily issue',
    () {
      final docs = _ciDocs().toLowerCase();
      for (final term in const [
        r'ci-audit\.yml',
        r'\bdaily\b|\bonce (?:a|per) day\b',
        r'\bmain\b',
        r'server[^.!?]*\bmr\b',
        r'client[^.!?]*\bpg\b',
        r'(?:without|exclud\w*|omit\w*|skip\w*)[^.!?]*\bperf\b',
        r'(?:without|exclud\w*|omit\w*|skip\w*)[^.!?]*\bload\b',
        r'\bfail\w*\b',
        r'(?<![\w-])ci-audit(?![\w.-])',
        r'\b(?:opens?|creates?)\b',
        r'\bcomments?\b',
        r'\b(?:one|once|single)\b[^.!?]*\b(?:utc day|day[^.!?]*utc)\b',
      ]) {
        expect(
          docs,
          matches(term),
          reason: 'The audit runbook should cover $term',
        );
      }
    },
  );
}

// Scope the checks to the Markdown list containing the required suites, not
// links in prose or examples in another list (such as the audit instructions).
Iterable<Set<String>> _suiteLists(String docs) {
  const item = r'[ \t]*(?:[-+*]|\d+[.)])[ \t]+\S[^\n]*';
  const continuation = r'[ \t]{2,}\S[^\n]*';
  final lists = RegExp(
    '^$item(?:\\n(?:[ \\t]*\\n)*(?:$item|$continuation))*',
    multiLine: true,
  );
  final testPath = RegExp(r'\btest/[\w/-]+_test\.dart\b');
  return lists
      .allMatches(docs)
      .map(
        (list) =>
            testPath.allMatches(list[0]!).map((match) => match[0]!).toSet(),
      );
}

String _ciDocs() {
  final file = File.fromUri(_root.resolve('docs/ci.md'));
  expect(file.existsSync(), isTrue, reason: 'Missing CI runbook: docs/ci.md');
  return file.readAsStringSync();
}

YamlMap _workflow(String name) {
  final file = File.fromUri(_root.resolve('.github/workflows/$name'));
  expect(file.existsSync(), isTrue, reason: 'Missing workflow: $name');
  return loadYaml(file.readAsStringSync()) as YamlMap;
}

Iterable<YamlMap> _jobs(YamlMap workflow) =>
    (workflow['jobs'] as YamlMap).values.whereType<YamlMap>();

Iterable<YamlMap> _steps(YamlMap job) =>
    (job['steps'] as YamlList? ?? const []).whereType<YamlMap>();

Iterable<_Suite> _suites(Uri package) sync* {
  for (final file in Directory.fromUri(
    package.resolve('test/'),
  ).listSync(recursive: true).whereType<File>()) {
    if (!file.path.endsWith('_test.dart') ||
        file.uri.pathSegments.contains('_bundle')) {
      continue;
    }
    final source = file.readAsStringSync();
    final path = file.uri.path.substring(package.path.length);
    final declaration = RegExp(
      r'^@Tags\s*\(\s*(?:<String>)?\[([^\]]*)\]',
      multiLine: true,
    ).firstMatch(source);
    final tags = RegExp(
      '''['"]([^'"]+)['"]''',
    ).allMatches(declaration?[1] ?? '').map((match) => match[1]!).toSet();
    yield (path: path, uri: file.uri, tags: tags);
    // A client library can contain both ordinary and individually pg-tagged
    // tests. Check both cases so a file-only invocation cannot run its unit tests.
    if (package == _client &&
        !tags.contains('pg') &&
        RegExp(r'''\btags:\s*\[(?:[^\]]*?)['"]pg['"]''').hasMatch(source)) {
      yield (path: '$path (pg cases)', uri: file.uri, tags: {...tags, 'pg'});
    }
  }
}

// Test files that declare the `timing` tag at library, group or test level,
// each with whether its @TestOn selects only browsers, as
// scripts/test_tags.py (the one tag parser, with its own fixtures in
// scripts/test_run_tests_timing.py) reads them.
Future<Map<Uri, bool>> _timingSuites(Uri package) async {
  final files = [
    for (final file in Directory.fromUri(
      package.resolve('test/'),
    ).listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('_test.dart') &&
          !file.uri.pathSegments.contains('_bundle'))
        file.path,
  ];
  Future<Set<String>> tagged(List<String> arguments) async {
    final result = await Process.run('python3', [
      _root.resolve('scripts/test_tags.py').toFilePath(),
      ...arguments,
      Directory.fromUri(package).path,
      ...files,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return const LineSplitter().convert(result.stdout as String).toSet();
  }

  final timing = await tagged(['declares', 'timing']);
  final browser = await tagged(['browser']);
  return {for (final path in timing) File(path).uri: browser.contains(path)};
}

bool _routineMeritRank(_Suite suite) =>
    suite.tags.contains('mr') &&
    !suite.tags.contains('perf') &&
    !suite.tags.contains('load');

Iterable<_TestRun> _selecting(List<_TestRun> runs, _Suite suite) => runs.where((
  run,
) {
  final paths = run.args.rest.isEmpty ? const ['test'] : run.args.rest;
  return paths.any((path) {
        final uri = run.cwd.resolve(path);
        final directory = Directory.fromUri(uri);
        return directory.existsSync()
            ? suite.uri.toString().startsWith(directory.absolute.uri.toString())
            : suite.uri == uri;
      }) &&
      run.args
          .multiOption('tags')
          .every(
            (selector) =>
                BooleanSelector.parse(selector).evaluate(suite.tags.contains),
          ) &&
      !run.args
          .multiOption('exclude-tags')
          .any(
            (selector) =>
                BooleanSelector.parse(selector).evaluate(suite.tags.contains),
          );
});

_TestRun _expectOne(List<_TestRun> runs, _Suite suite) {
  final selected = _selecting(runs, suite).toList();
  expect(selected, hasLength(1), reason: '${suite.path} (${suite.tags})');
  return selected.single;
}

bool _isTest(_Command command) => command.argv.firstOrNull == 'test';

List<_TestRun> _testRuns(List<_Command> commands) => [
  for (final command in commands.where(_isTest))
    (cwd: command.cwd, args: _testArgs.parse(command.argv.skip(1))),
];

String? _workingDirectory(YamlMap scope) =>
    ((scope['defaults'] as YamlMap?)?['run'] as YamlMap?)?['working-directory']
        as String?;

Future<List<_Command>> _auditCommands(
  String tool, {
  required String job,
}) async {
  final workflow = _workflow('ci-audit.yml');
  final testScript = RegExp('\\b$tool\\s+test\\b');
  final migration = RegExp(r'\bdart\s+run\s+\S*run_migrations_once\.dart\b');
  final commands = <_Command>[];
  final jobs = workflow['jobs'] as YamlMap;
  expect(jobs.containsKey(job), isTrue, reason: 'Missing audit job: $job');
  final selected = jobs[job] as YamlMap;
  for (final job in [selected]) {
    final steps = _steps(job).where((step) => step['run'] is String);
    if (!steps.any((step) => testScript.hasMatch(step['run'] as String))) {
      continue;
    }
    for (final step in steps) {
      final script = step['run'] as String;
      if (!testScript.hasMatch(script) &&
          !(tool == 'dart' && migration.hasMatch(script))) {
        continue;
      }
      commands.addAll(
        await _capture(
          script,
          cwd: _root.resolve(
            step['working-directory'] as String? ??
                _workingDirectory(job) ??
                _workingDirectory(workflow) ??
                '.',
          ),
          env: {
            for (final scope in [workflow, job, step])
              for (final entry
                  in (scope['env'] as YamlMap? ?? const {}).entries)
                '${entry.key}': '${entry.value}',
          },
        ),
      );
    }
  }
  expect(
    commands.where((command) => command.tool == tool && _isTest(command)),
    isNotEmpty,
    reason: 'The audit must invoke $tool test.',
  );
  return commands.where((command) => command.tool == tool).toList();
}

Future<List<_TestRun>> _pipelinePgRuns() async {
  final pipeline = _workflow('pipeline.yml');
  final jobs = pipeline['jobs'] as YamlMap;
  final planner = _steps(
    jobs['changes'] as YamlMap,
  ).singleWhere((step) => step['id'] == 'plan');
  final plan = await _bash(
    planner['run'] as String,
    cwd: _root,
    env: {
      'SERVER': 'full',
      'CLIENT': 'skip',
      'RUN_PG': 'true',
      'WEB': 'false',
      'DEPLOY': 'false',
      'SERVER_CHANGED': 'true',
      'PG_SHARDS': '${(planner['env'] as YamlMap)['PG_SHARDS']}',
      'GITHUB_OUTPUT': '/dev/null',
    },
  );
  final matrix =
      jsonDecode(
            const LineSplitter()
                .convert(plan)
                .singleWhere((line) => line.startsWith('shards='))
                .substring('shards='.length),
          )
          as List<dynamic>;
  final pg = matrix.cast<Map<String, dynamic>>().where(
    (entry) => (entry['target'] as String).startsWith('pg-'),
  );
  expect(pg, isNotEmpty);
  final branch = RegExp(r'^ +pg\)\s*\n([\s\S]*?)^ +;;\s*$', multiLine: true);
  final bodies = [
    for (final step in _steps(jobs['test-shards'] as YamlMap))
      for (final match in branch.allMatches(step['run'] as String? ?? ''))
        match[1]!,
  ];
  expect(bodies, isNotEmpty);
  return _testRuns([
    for (final shard in pg)
      for (final body in bodies)
        ...await _capture(
          '''
unset TENTURA_TEST_PG_POOL_SIZE
reports=/app/test-reports
allow_empty() { "\$@"; }
apt-get() { return 0; }
npm() { return 0; }
$body
''',
          cwd: _root,
          env: {
            'SERVER_MODE': 'full',
            'SHARD': shard['shard'] as String,
            'SHARD_NAME': shard['target'] as String,
          },
        ),
  ]);
}

Future<List<_Command>> _capture(
  String script, {
  required Uri cwd,
  required Map<String, String> env,
}) async {
  final temp = Directory.systemTemp.createTempSync('ci-test-argv-');
  try {
    final trace = File('${temp.path}/trace')..createSync();
    for (final tool in const ['dart', 'flutter']) {
      File('${temp.path}/$tool').writeAsStringSync(r'''
#!/bin/bash
printf '%s\0' "$PWD" "${0##*/}" "$#" "$@" >> "$CI_TEST_TRACE"
''');
      expect(
        (await Process.run('chmod', ['+x', '${temp.path}/$tool'])).exitCode,
        0,
      );
    }
    final workspace = Directory.fromUri(_root).path;
    String expand(String value) => value.replaceAllMapped(
      RegExp(r'\$\{\{\s*(.*?)\s*\}\}'),
      (match) => switch (match[1]) {
        'github.workspace' => workspace,
        final String key when key.startsWith('env.') =>
          env[key.substring(4)] ?? '',
        final String key
            when key.startsWith('secrets.') || key.startsWith('vars.') =>
          'fixture',
        final key => throw UnsupportedError('CI replay does not know $key'),
      },
    );
    await _bash(
      expand(script),
      cwd: cwd,
      env: {
        ...env.map((key, value) => MapEntry(key, expand(value))),
        'GITHUB_WORKSPACE': workspace,
        'GITHUB_OUTPUT': '/dev/null',
        'GITHUB_ENV': '/dev/null',
        'CI_TEST_TRACE': trace.path,
        'PATH': '${temp.path}:${Platform.environment['PATH']}',
      },
    );
    final fields = trace.readAsStringSync().split('\x00')..removeLast();
    final commands = <_Command>[];
    for (var i = 0; i < fields.length;) {
      final directory = Directory(fields[i++]).uri;
      final tool = fields[i++];
      final argc = int.parse(fields[i++]);
      commands.add((
        cwd: directory,
        tool: tool,
        argv: fields.sublist(i, i + argc),
      ));
      i += argc;
    }
    return commands;
  } finally {
    temp.deleteSync(recursive: true);
  }
}

Future<String> _bash(
  String script, {
  required Uri cwd,
  required Map<String, String> env,
}) async {
  final result = await Process.run(
    'timeout',
    ['--kill-after=2s', '10s', 'bash', '-eo', 'pipefail', '-c', script],
    workingDirectory: Directory.fromUri(cwd).path,
    environment: env,
  );
  expect(result.exitCode, 0, reason: '${result.stderr}\n${result.stdout}');
  return result.stdout as String;
}
