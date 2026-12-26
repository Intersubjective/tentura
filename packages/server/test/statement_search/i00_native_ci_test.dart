@Tags(['repo-files', 'toolchain'])
@Timeout(Duration(minutes: 20))
library;

// Same workflow and selector parsers as the CI architecture suites.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:boolean_selector/boolean_selector.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'statement_contract_fixture.dart';

const _crate = 'native/statement_encoder';
const _cargo = 'cargo test --locked --manifest-path $_crate/Cargo.toml';
const _fixtures = 'scripts/statement_search/native_encoder.sh';
const _linkage = 'scripts/statement_search/native_linkage.sh';
const _mount = 'TENTURA_ENCODER_DIR';
const _owner = 'intersubjective/tentura';
Directory _scratch() {
  final dir = Directory.systemTemp.createTempSync('native-ci-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

ProcessResult _run(
  List<String> command, {
  Directory? cwd,
  Map<String, String> env = const {},
}) {
  final clean = Map.of(Platform.environment)..remove(_mount);
  return Process.runSync(
    'timeout',
    ['--kill-after=10s', '15m', ...command],
    workingDirectory: (cwd ?? repo).path,
    includeParentEnvironment: false,
    environment: {...clean, 'CARGO_NET_OFFLINE': 'true', ...env},
  );
}

String _output(ProcessResult result, {int exit = 0}) {
  final output = '${result.stdout}\n${result.stderr}';
  expect(result.exitCode, exit, reason: output);
  return output;
}

final _workflows = {
  for (final file in Directory(
    '${repo.path}/.github/workflows',
  ).listSync().whereType<File>())
    if (RegExp(r'\.ya?ml$').hasMatch(file.path))
      file.uri.pathSegments.last: loadYaml(file.readAsStringSync()) as YamlMap,
};

class _Job {
  _Job(this.workflow, this.id);
  final String workflow;
  final String id;
  YamlMap get flow => _workflows[workflow]!;
  YamlMap get job => (flow['jobs'] as YamlMap)[id] as YamlMap;
  Iterable<YamlMap> get steps =>
      (job['steps'] as YamlList? ?? []).cast<YamlMap>();
  Iterable<String> get needs => switch (job['needs']) {
    final String name => [name],
    final YamlList list => list.cast<String>(),
    _ => const [],
  };
  String get commands => steps.map((step) => step['run'] ?? '').join('\n');
  bool get assets =>
      commands.contains(_fixtures) ||
      commands.contains(_linkage) ||
      '$job ${flow['env']}'.contains(_mount);
  bool get planning =>
      id == 'changes' ||
      (job['outputs'] as YamlMap?)?.containsKey('native') == true;
  // The release job and the planner that keys its artifacts name the crate
  // too, but they validate nothing. The runtime image suite covers them.
  bool get native =>
      assets ||
      (id != 'build-server' && !planning && commands.contains(_crate));
  bool on(String event) => switch (flow['on']) {
    final YamlMap events => events.containsKey(event),
    final YamlList events => events.contains(event),
    final String name => name == event,
    _ => false,
  };

  @override
  String toString() => '$workflow: $id';
}

final _jobs = [
  for (final file in _workflows.keys)
    for (final id in (_workflows[file]!['jobs'] as YamlMap).keys.cast<String>())
      _Job(file, id),
];
final _pipelineCargo = _jobs.where(
  (j) =>
      j.workflow == 'pipeline.yml' && j.native && j.commands.contains(_crate),
);
final _trusted = _jobs.where((j) => j.assets);

// Evaluate simple Actions gates for actual event combinations, rather than
// accepting a repository check that can be bypassed via an OR. Unknown terms
// must not silently count as a safe condition.
bool _starts(
  _Job job,
  String event, {
  bool selected = true,
  bool enabled = true,
  String repository = _owner,
  String branch = 'main',
  bool fork = false,
  bool cancelled = false,
  Map<String, String> context = const {},
}) {
  if (!job.on(event)) return false;
  if (job.flow['on'] case final YamlMap events) {
    if (events[event] case final YamlMap trigger) {
      final branches = trigger['branches'] as YamlList?;
      if (branches != null && !branches.contains(branch)) return false;
    }
  }
  final values = {
    'github.repository': repository,
    'github.event_name': event,
    'github.ref': 'refs/heads/$branch',
    'github.ref_name': branch,
    'github.event.pull_request.head.repo.fork': '$fork',
    'github.event.pull_request.head.repo.full_name': fork
        ? 'fork/tentura'
        : repository,
    'needs.changes.outputs.native': '$selected',
    'needs.changes.result': 'success',
    'needs.test-shards.result': 'success',
    'needs.build-web.result': 'success',
    'needs.build-server.result': 'success',
    for (final output in ['web', 'server_image', 'deploy'])
      'needs.changes.outputs.$output': 'false',
    'github.event.inputs.collect_coverage': 'false',
    'github.event.inputs.run_realtime_multiclient': 'false',
    ...context,
  };
  final gate = (job.job['if'] ?? 'true')
      .toString()
      .replaceAll(r'${{', '')
      .replaceAll('}}', '')
      .trim()
      .replaceAll('always()', 'true')
      .replaceAll('cancelled()', '$cancelled')
      .replaceAllMapped(
        RegExp(r"contains\(\s*fromJSON\('([^']+)'\)\s*,\s*([\w.-]+)\s*\)"),
        (match) {
          final allowed = jsonDecode(match[1]!) as List<Object?>;
          final result =
              values[match[2]] ?? fail('Unknown result in $job: ${match[2]}');
          return '${allowed.contains(result)}';
        },
      )
      .replaceAllMapped(
        RegExp(r"([\w.-]+\.[\w.-]+)(?:\s*(==|!=)\s*'?(\w[\w./-]*)'?)?"),
        (match) {
          final key = match[1]!;
          final value =
              values[key] ??
              (RegExp(r'^(vars|inputs|github\.event\.inputs)\.').hasMatch(key)
                  ? '$enabled'
                  : fail('Unhandled gate input $key in $job'));
          final equals =
              value.toLowerCase() == (match[3] ?? 'true').toLowerCase();
          return '${match[2] == '!=' ? !equals : equals}';
        },
      );
  final expression = BooleanSelector.parse(gate)
    ..validate((name) => name == 'true' || name == 'false');
  return expression.evaluate((name) => name == 'true');
}

void _readOnly(_Job job, {bool checkout = false}) {
  final permissions = job.job['permissions'] ?? job.flow['permissions'];
  if (permissions == 'read-all') return;
  expect(
    permissions,
    isA<YamlMap>(),
    reason: '$job must declare read-only permissions',
  );
  if (checkout) {
    expect((permissions as YamlMap)['contents'], 'read', reason: '$job');
  }
  expect(
    (permissions as YamlMap).values,
    everyElement(isIn(['read', 'none'])),
    reason: '$job',
  );
}

void _noPublish(_Job job, {bool planning = false}) {
  _readOnly(job);
  final environment = job.job['environment'];
  expect(
    environment is YamlMap ? environment['name'] : environment,
    isNot(isIn(['dev', 'prod', 'production'])),
    reason: '$job',
  );
  for (final step in [job.job, ...job.steps]) {
    final action = '${step['uses']} ${step['run']}';
    expect(
      action,
      isNot(
        matches(
          RegExp(
            r'docker\s+push|imagetools\s+create|--push\b|deploy[-./]|build-push-action|gh\s+release',
            caseSensitive: false,
          ),
        ),
      ),
      reason: '$job',
    );
    if (action.contains('docker login') || action.contains('login-action')) {
      // The existing planner may look up a cached image only for deploys.
      expect(planning, isTrue, reason: '$job must not log in');
      expect(step['if'], startsWith("steps.diff.outputs.deploy == 'true' &&"));
    }
  }
}

void _lockedCargo() {
  final output = _output(_run(_cargo.split(' ')));
  final passed = RegExp(
    r'test result: ok\. (\d+) passed;',
  ).allMatches(output).fold(0, (n, match) => n + int.parse(match[1]!));
  print('Model-free locked Cargo: $passed passed');
  expect(passed, greaterThan(0));

  final temp = _scratch();
  final copy = Directory('${temp.path}/$_crate')..createSync(recursive: true);
  for (final path in ['src', 'tests', 'build.rs', 'Cargo.toml', 'Cargo.lock']) {
    if (FileSystemEntity.typeSync('${repo.path}/$_crate/$path') !=
        FileSystemEntityType.notFound) {
      _output(_run(['cp', '-R', '$_crate/$path', copy.path]));
    }
  }
  final lock = File('${copy.path}/Cargo.lock');
  final original = lock.readAsBytesSync();
  final manifest = File('${copy.path}/Cargo.toml');
  final text = manifest.readAsStringSync();
  final changed = text.replaceFirst(
    RegExp(r'tokenizers = \{ version = "[^"]+"'),
    'tokenizers = { version = "=0.23.1"',
  );
  expect(changed, isNot(text));
  manifest.writeAsStringSync(changed);
  final drift = _run(_cargo.split(' '), cwd: temp);
  expect(drift.exitCode, isNonZero);
  expect(
    drift.stderr,
    matches('--locked|failed to select a version for .*tokenizers'),
  );
  expect(lock.readAsBytesSync(), original);

  final changes = _Job('pipeline.yml', 'changes');
  expect(
    changes.job['outputs'],
    contains('native'),
    reason: 'Expose the native change plan to CI',
  );
  final job = _pipelineCargo.single;
  expect(job.needs, contains('changes'));
  final step = job.steps.singleWhere((s) => '${s['run']}'.contains(_cargo));
  expect(
    (step['run'] as String).split('\n').map((line) => line.trim()),
    contains(_cargo),
  );
  expect(step['if'], isNull);
  expect(step['continue-on-error'] ?? false, isFalse);
  expect(job.job['continue-on-error'] ?? false, isFalse);
  for (final event in ['pull_request', 'push']) {
    for (final fork in [false, if (event == 'pull_request') true]) {
      for (final selected in [true, false]) {
        expect(
          _starts(job, event, selected: selected, fork: fork),
          selected,
          reason: '$event fork=$fork native=$selected',
        );
      }
    }
  }
}

void _verdict() {
  final check = _Job('pipeline.yml', 'pr-checks');
  expect(check.job['name'], 'PR checks');
  expect(
    check.job['if'],
    allOf(
      contains('always()'),
      contains("github.event_name == 'pull_request'"),
    ),
  );
  final verdict = check.steps.lastWhere((s) => s['run'] != null);
  final actual = <String, bool>{};
  final expected = <String, bool>{};
  for (final selected in [true, false]) {
    for (final result in ['success', 'failure', 'cancelled', 'skipped']) {
      String render(Object? value) => '$value'.replaceAllMapped(
        RegExp(r'\$\{\{\s*needs\.([\w-]+)\.(result|outputs.native)\s*\}\}'),
        (match) {
          if (match[2] == 'outputs.native') return '$selected';
          return _pipelineCargo.any((job) => job.id == match[1])
              ? result
              : 'success';
        },
      );
      final env = verdict['env'] as YamlMap;
      final run = _run(
        ['bash', '-eo', 'pipefail', '-c', render(verdict['run'])],
        cwd: _scratch(),
        env: {for (final key in env.keys.cast<String>()) key: render(env[key])},
      );
      final key = 'native=$selected, result=$result';
      actual[key] = run.exitCode == 0;
      expected[key] = result == 'success' || (!selected && result == 'skipped');
    }
  }
  expect(actual, expected);
  expect(check.needs, contains(_pipelineCargo.single.id));
}

void _safeCheckout(_Job job) {
  _readOnly(job, checkout: true);
  final checkout = job.steps.where(
    (s) => '${s['uses']}'.startsWith('actions/checkout@'),
  );
  expect(checkout, isNotEmpty);
  for (final step in checkout) {
    expect((step['with'] as YamlMap?)?['persist-credentials'], isFalse);
  }
}

void _forkChecks() {
  expect(
    _pipelineCargo,
    isNotEmpty,
    reason: 'No unprivileged native check for fork PRs',
  );
  for (final job in _jobs.where((j) => j.native)) {
    final material = '${job.flow['env']} ${job.job}';
    expect(
      material,
      isNot(
        matches(
          RegExp(
            r'upload-artifact|actions/cache|docker\s+(build|commit)|build-push-action|--cache-to',
          ),
        ),
      ),
      reason: '$job',
    );
    if (job.assets) continue;
    _safeCheckout(job);
    if (job.on('pull_request') && _starts(job, 'pull_request', fork: true)) {
      for (final trusted in _trusted) {
        expect(
          job.job['runs-on'],
          isNot(equals(trusted.job['runs-on'])),
          reason: '$job must not select the asset-bearing runner of $trusted',
        );
      }
    }
    expect(job.job['environment'], isNull);
    expect(
      material,
      isNot(
        matches(
          RegExp(
            r'secrets[.\[]|github\.token|TENTURA_ENCODER_DIR|models/encoder|--ignored',
            caseSensitive: false,
          ),
        ),
      ),
    );
  }
}

void _trustBoundary() {
  expect(_trusted, isNotEmpty, reason: 'No opt-in job for the staged model');
  for (final job in _trusted) {
    _safeCheckout(job);
    final events = job.flow['on'];
    final triggers = switch (events) {
      final YamlMap map => map.keys.cast<String>(),
      final YamlList list => list.cast<String>(),
      _ => ['$events'],
    };
    for (final event in triggers) {
      expect(
        _starts(job, event, repository: 'fork/tentura'),
        isFalse,
        reason: '$job on outside $event',
      );
      expect(
        _starts(job, event, enabled: false),
        isFalse,
        reason: '$job must skip when disabled',
      );
      if (event.startsWith('pull_request')) {
        for (final fork in [true, false]) {
          expect(
            _starts(job, event, fork: fork),
            isFalse,
            reason: '$job on $event fork=$fork',
          );
        }
      }
    }
    expect(
      ['push', 'workflow_dispatch'].any((event) => _starts(job, event)),
      isTrue,
      reason: 'The trusted job must be reachable when enabled',
    );
  }
}

void _nativeOnly() {
  final plan = _output(
    _run([
      'bash',
      '-c',
      'echo $_crate/src/lib.rs | python3 scripts/ci_changes.py',
    ]),
  );
  expect(
    plan.split('\n'),
    containsAll([
      'native=true',
      'deploy=true',
      'server_image=true',
      'web=false',
    ]),
  );
  // The plan alone must not release anything from a pull request.
  for (final id in ['build-server', 'deploy-dev']) {
    for (final fork in [true, false]) {
      expect(
        _starts(
          _Job('pipeline.yml', id),
          'pull_request',
          fork: fork,
          context: {
            'needs.changes.outputs.server_image': 'true',
            'needs.changes.outputs.deploy': 'true',
          },
        ),
        isFalse,
        reason: '$id on a pull request, fork=$fork',
      );
    }
  }
  final validation = _closure(_jobs.where((job) => job.native));
  expect(validation, isNotEmpty);
  for (final job in validation) {
    _noPublish(
      job,
      planning: job.planning,
    );
  }
}

// Follow the needs edges, not file membership. A locally reusable workflow
// is another set of jobs to review, not itself a publishing operation.
Iterable<_Job> _closure(Iterable<_Job> roots) sync* {
  final pending = roots.toList();
  final visited = <String>{};
  while (pending.isNotEmpty) {
    final job = pending.removeLast();
    if (!visited.add('$job')) continue;
    yield job;
    for (final id in job.needs) {
      pending.add(_Job(job.workflow, id));
    }
    final call = job.job['uses'];
    if (call is String && call.startsWith('./.github/workflows/')) {
      final file = call.split('/').last;
      expect(_workflows, contains(file));
      pending.addAll(_jobs.where((j) => j.workflow == file));
    }
  }
}

// Compare decisions rather than spelling: a reordered guard or equivalent
// expression must not change the ordinary pipeline's release behavior.
void _releaseDecisions() {
  for (final event in ['pull_request', 'push', 'workflow_dispatch']) {
    for (final enabled in [true, false]) {
      for (final (id, output) in [
        ('build-web', 'web'),
        ('build-server', 'server_image'),
      ]) {
        final job = _Job('pipeline.yml', id);
        expect(
          _starts(
            job,
            event,
            enabled: false,
            context: {
              'needs.changes.outputs.$output': '$enabled',
            },
          ),
          event != 'pull_request' && enabled,
          reason: '$job $event $output=$enabled',
        );
      }
      final deploy = _Job('pipeline.yml', 'deploy-dev');
      for (final dependency in deploy.needs) {
        for (final result in ['success', 'failure', 'cancelled', 'skipped']) {
          final allowed =
              result == 'success' ||
              (result == 'skipped' &&
                  ['build-web', 'build-server'].contains(dependency));
          expect(
            _starts(
              deploy,
              event,
              enabled: false,
              context: {
                'needs.changes.outputs.deploy': '$enabled',
                'needs.$dependency.result': result,
              },
            ),
            event != 'pull_request' && enabled && allowed,
            reason: '$event deploy=$enabled $dependency=$result',
          );
        }
      }
      expect(
        _starts(
          deploy,
          event,
          enabled: false,
          cancelled: true,
          context: {'needs.changes.outputs.deploy': '$enabled'},
        ),
        isFalse,
      );
    }
  }
}

void _manual() {
  _releaseDecisions();
  bool dispatched(_Job job) {
    if (!_starts(job, 'workflow_dispatch', branch: 'integration')) return false;
    // Actions implicitly skips dependants of a skipped job unless their
    // guard explicitly requests evaluation regardless of upstream status.
    return '${job.job['if']}'.contains('always()') ||
        job.needs.every((id) => dispatched(_Job(job.workflow, id)));
  }

  // The ordinary all-jobs dispatch may include Cargo too. Find a run whose
  // active roots are confined to native validation and its prerequisites.
  // In particular a read-only planner need not invoke either native CLI.
  final workflows = _jobs
      .where((j) => j.native && dispatched(j))
      .map((j) => j.workflow)
      .toSet();
  final validation = <_Job>[];
  for (final workflow in workflows) {
    final active = _jobs
        .where((j) => j.workflow == workflow && dispatched(j))
        .toList();
    final path = _closure(active.where((j) => j.native)).toList();
    final included = path.map((j) => j.id).toSet();
    if (active.every((j) => included.contains(j.id) || j.planning)) {
      validation.addAll(_closure(active));
    }
  }
  expect(
    validation,
    isNotEmpty,
    reason: 'No isolated manual native validation on an integration ref',
  );
  for (final job in validation) {
    _noPublish(job, planning: job.planning);
    for (final step in job.steps.where(
      (s) => '${s['uses']}'.startsWith('actions/checkout@'),
    )) {
      final ref = (step['with'] as YamlMap?)?['ref'];
      expect(
        ref,
        isIn([
          null,
          r'${{ github.ref }}',
          r'${{ github.sha }}',
          r'${{ github.ref_name }}',
        ]),
      );
    }
  }
}

void _executable(Directory root, String path, String source) {
  final file = File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(source);
  _output(_run(['chmod', '+x', file.path]));
}

// Run the actual shell fragments as separate Actions steps, replacing only
// their two probe executables. A success control proves both were reached.
void _fixtureSteps() {
  final missing = _run(['bash', _fixtures]);
  _output(missing, exit: 3);
  expect(missing.stderr, allOf(contains('unavailable'), contains(_mount)));
  expect(
    _trusted,
    isNotEmpty,
    reason: 'No CI runner executes the model checks',
  );
  for (final job in _trusted) {
    expect(job.job['continue-on-error'] ?? false, isFalse);
    final steps = job.steps.where(
      (s) =>
          '${s['run']}'.contains(_fixtures) || '${s['run']}'.contains(_linkage),
    );
    // With no mount, run the real entry points. Also inject each failure
    // separately so an ignored first failure cannot hide behind a second.
    for (final (encoder, linkage) in [
      (null, null),
      (0, 0),
      (1, 0),
      (3, 0),
      (0, 1),
      (0, 3),
    ]) {
      final temp = _scratch();
      final trace = File('${temp.path}/calls')..createSync();
      for (final (path, status) in [
        (_fixtures, encoder),
        (_linkage, linkage),
      ]) {
        _executable(
          temp,
          path,
          '#!/bin/bash\necho $path >> "${trace.path}"\n'
          '${status == null ? 'exec bash "${repo.path}/$path"' : 'exit $status'}\n',
        );
      }
      var exit = 0;
      final stderr = StringBuffer();
      for (final step in steps) {
        expect(step['continue-on-error'] ?? false, isFalse);
        expect(
          step['if'],
          isNull,
          reason: 'Missing assets must not skip the probe',
        );
        final run = _run(
          [
            'bash',
            '-eo',
            'pipefail',
            '-c',
            step['run'] as String,
          ],
          cwd: temp,
          env: {if (encoder != null) _mount: temp.path},
        );
        stderr.write(run.stderr);
        exit = run.exitCode;
        if (exit != 0) break;
      }
      final calls = trace.readAsLinesSync();
      if (encoder == null) {
        expect(calls, isNotEmpty);
        expect(
          exit,
          3,
          reason: 'The enabled job must propagate an unavailable mount',
        );
        expect(
          stderr.toString(),
          allOf(contains('unavailable'), contains(_mount)),
        );
      } else if (encoder == 0 && linkage == 0) {
        expect(exit, 0);
        expect(calls, unorderedEquals([_fixtures, _linkage]));
      } else {
        expect(calls, contains(encoder == 0 ? _linkage : _fixtures));
        expect(exit, isNonZero, reason: 'encoder=$encoder linkage=$linkage');
      }
    }
  }
}

// Exercise the offline operator CLI independently of CI registration. Before
// the target probe exists, observe the existing native check: a successful
// host inference must not count as a load inside the runtime base. The job
// replay independently requires both named commands, not either one.
ProcessResult _probe({String? bundle, Directory? bin}) {
  final probe = File('${repo.path}/$_linkage').existsSync()
      ? _linkage
      : _fixtures;
  print('Offline check: $probe');
  return _run(
    ['bash', probe],
    env: {
      _mount: ?bundle,
      if (bin != null) 'PATH': '${bin.path}:${Platform.environment['PATH']}',
    },
  );
}

// Only the real inference check uses licensed bytes. For prerequisite and
// process failures use the pinned layout, version metadata and sparse files
// of the declared lengths, never copies from a developer's mounted model.
Directory _syntheticBundle({bool tokenizer = true}) {
  final dir = _scratch();
  final manifest = contract('model/manifest');
  File('${dir.path}/bundle.json').writeAsStringSync(
    jsonEncode({
      for (final field in ['encoderVersion', 'backgroundVersion'])
        field: manifest[field],
    }),
  );
  for (final entry in rows(manifest, 'files')) {
    final path = entry['path']! as String;
    if (!tokenizer && path == 'tokenizer.json') continue;
    final payload = File('${dir.path}/$path')..createSync(recursive: true);
    payload.openSync(mode: FileMode.write)
      ..truncateSync(entry['size']! as int)
      ..closeSync();
  }
  return dir;
}

void _unavailable(String state) {
  final temp = _scratch();
  _executable(temp, 'docker', '#!/bin/bash\nexit 42\n');
  final result = _probe(
    bin: temp,
    bundle: switch (state) {
      'docker' => _syntheticBundle().path,
      'missing' => '${temp.path}/absent',
      _ => null,
    },
  );
  _output(result, exit: 3);
  expect(result.stderr, contains('unavailable'));
  expect(result.stderr, contains(state == 'docker' ? 'docker' : _mount));
}

void _incomplete() {
  final bundle = _syntheticBundle(tokenizer: false);
  final bin = _scratch();
  _executable(bin, 'docker', '#!/bin/bash\nexit 0\n');
  final report = _output(_probe(bundle: bundle.path, bin: bin), exit: 1);
  expect(report, contains('tokenizer.json'));
}

void _containerFailure() {
  final bin = _scratch();
  final marker = File('${bin.path}/attempted');
  _executable(bin, 'docker', '''
#!/bin/bash
if [[ " \$* " == *" run "* ]]; then
  touch "${marker.path}"
  exit 42
fi
exit 0
''');
  _output(_probe(bundle: _syntheticBundle().path, bin: bin), exit: 1);
  expect(
    marker.existsSync(),
    isTrue,
    reason: 'The container must actually have run',
  );
}

// A successful container exit is not evidence that the measured vectors
// matched. Change one synthetic passage mean and get the real N01 report.
void _comparisonFailure() {
  final bin = _scratch();
  final reference = contract('model/reference');
  final tolerance = reference['cpuTolerance']! as num;
  final ru = rows(
    reference,
    'passages',
  ).singleWhere((r) => r['language'] == 'RU');
  ru['mean'] = (ru['mean']! as num) + tolerance * 10;
  final observed = File('${bin.path}/observed.json')
    ..writeAsStringSync(jsonEncode(reference));
  final comparison = _run([
    'bash',
    'scripts/statement_search/model_manifest.sh',
    '--compare',
    observed.path,
  ]);
  final report = _output(comparison, exit: 1);
  expect(report, contains('outside CPU tolerance'));
  final max = RegExp(r'maxAbsDiff=([^\s]+)').firstMatch(report);
  expect(max, isNotNull);
  expect(double.parse(max![1]!), greaterThan(tolerance));
  final marker = File('${bin.path}/reported');
  _executable(bin, 'docker', '''
#!/bin/bash
if [[ " \$* " == *" run "* ]]; then
  cat <<'REPORT'
runtimeVersion=1.32.0
1 passed
NL: maxAbsDiff=0 cpuTolerance=$tolerance
EN: maxAbsDiff=0 cpuTolerance=$tolerance
RU: maxAbsDiff=${max[1]} cpuTolerance=$tolerance
${comparison.stdout}
REPORT
  touch "${marker.path}"
fi
exit 0
''');
  final result = _probe(bundle: _syntheticBundle().path, bin: bin);
  expect(
    marker.existsSync(),
    isTrue,
    reason: 'No target container delivered the out-of-tolerance RU result',
  );
  final failure = _output(result, exit: 1);
  expect(
    failure,
    matches(
      RegExp('maxAbsDiff|tolerance|comparison|drift', caseSensitive: false),
    ),
  );
}

void _targetBase() {
  final configured = Platform.environment[_mount];
  if (configured == null || configured.isEmpty) {
    fail('unavailable: set $_mount to the staged model directory');
  }
  final directory = Directory(repo.uri.resolve(configured).toFilePath());
  if (!directory.existsSync()) fail('unavailable: $_mount is not a directory');
  final bundle = directory.resolveSymbolicLinksSync();
  final dockerfile = artifact(
    'packages/server/Dockerfile.runtime',
  ).readAsStringSync();
  final base = RegExp(
    r'^FROM\s+(\S+)',
    multiLine: true,
  ).firstMatch(dockerfile)![1]!;
  final bin = _scratch();
  final trace = File('${bin.path}/docker.jsonl')..createSync();
  final docker = _output(_run(['which', 'docker'])).trim();
  // Forward to the real engine. Request loader diagnostics *inside* the
  // container to distinguish both shared objects from a static Rust test.
  _executable(bin, 'docker', '''
#!/usr/bin/env python3
import json, os, subprocess, sys
args = sys.argv[1:]
if 'run' not in args or '$base' not in args:
    os.execv('$docker', ['$docker', *args])
args[args.index('$base'):args.index('$base')] = ['-e', 'LD_DEBUG=libs']
p = subprocess.run(['$docker', *args], stderr=subprocess.PIPE)
libs = [s for s in ('libstatement_encoder.so', 'libonnxruntime.so.1')
        if any(b'calling init:' in line and s.encode() in line for line in p.stderr.splitlines())]
with open('${trace.path}', 'a') as log:
    print(json.dumps([args, libs, p.returncode]), file=log)
sys.stderr.buffer.write(p.stderr)
sys.exit(p.returncode)
''');
  final result = _probe(bundle: bundle, bin: bin);
  final output = _output(result);
  expect(
    trace.readAsLinesSync(),
    isNotEmpty,
    reason:
        'Host checks passed without loading the encoder in a container of $base',
  );
  expect(output, contains(base));
  expect(output, matches(r'runtimeVersion=1\.32\.0(?:\s|$)'));
  expect(output, matches(r'\b(?:[1-9]\d* passed|passed=[1-9]\d*)\b'));
  // Match a language to its own measurement, not an unrelated language
  // token in a log line or a global maximum following a list of languages.
  Iterable<double> measurements(String report, String label) => RegExp(
    label + r'["\s:=]+([-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?)',
    caseSensitive: false,
  ).allMatches(report).map((m) => double.parse(m[1]!));
  final tolerance = contract('model/reference')['cpuTolerance']! as num;
  final reported = measurements(output, 'cpuTolerance');
  expect(
    reported,
    isNotEmpty,
    reason: 'The comparison must report cpuTolerance',
  );
  expect(reported, everyElement(tolerance));
  final languages = RegExp(r'\b(NL|EN|RU)\b', caseSensitive: false);
  final compared = <String>{};
  for (final row in output.split(RegExp(r'[\n{};]'))) {
    final labels = languages
        .allMatches(row)
        .map((m) => m[1]!.toUpperCase())
        .toSet();
    final measured = measurements(row, 'maxAbsDiff');
    if (labels.length != 1 || measured.isEmpty) continue;
    expect(measured, everyElement(inInclusiveRange(0, tolerance)), reason: row);
    compared.add(labels.single);
  }
  expect(
    compared,
    containsAll(['NL', 'EN', 'RU']),
    reason: 'Missing per-language maxAbsDiff',
  );
  expect(
    measurements(output, 'maxAbsDiff'),
    everyElement(inInclusiveRange(0, tolerance)),
  );
  final runs = trace.readAsLinesSync().map(
    (line) => jsonDecode(line) as List<Object?>,
  );
  expect(runs, isNotEmpty, reason: 'No docker run on $base');
  for (final run in runs) {
    final args = (run.first! as List<Object?>).cast<String>().takeWhile(
      (arg) => arg != base,
    );
    expect(args.join(' '), matches(r'--net(?:work)?[ =]none\b'));
    final mount = args.singleWhere(
      (arg) => arg.contains(bundle),
    );
    expect(mount, matches(r'[:,](?:ro|readonly)(?:,|$)'));
    expect(
      run[1],
      containsAll(['libstatement_encoder.so', 'libonnxruntime.so.1']),
    );
    expect(run[2], 0);
  }
}

void main() {
  group('Native validation', () {
    test(
      'selected PRs and main pushes run model-free locked Cargo and refuse lock drift',
      _lockedCargo,
    );
    test(
      'PR checks require a successful selected native job and allow unselected skips',
      _verdict,
    );
    test(
      'fork checks use read-only checkout without credentials or licensed assets',
      _forkChecks,
    );
    test(
      'only an enabled owner run outside pull requests can use the trusted host',
      _trustBoundary,
    );
    test(
      'native changes release the server image only outside pull requests and '
      'validation jobs cannot publish or deploy',
      _nativeOnly,
    );
    test(
      'manual branch validation is isolated and preserves existing release gates',
      _manual,
    );
    test(
      'the trusted job runs both probes and fails on errors and unavailable assets',
      _fixtureSteps,
    );
  });
  group('Trusted target-base linkage', () {
    test(
      'distinguishes unavailable mounts and Docker from a missing tokenizer',
      () {
        _unavailable('unset');
        _unavailable('missing');
        _incomplete();
        _unavailable('docker');
      },
    );
    test(
      'propagates failure after the target container starts',
      _containerFailure,
    );
    test(
      'rejects out-of-tolerance inference even when the container exits successfully',
      _comparisonFailure,
    );
    test(
      'loads both shared libraries offline with a read-only model and reproduces all three languages',
      _targetBase,
    );
  });
}
