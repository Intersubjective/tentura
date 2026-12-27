@Tags(['repo-files', 'toolchain'])
@Timeout(Duration(minutes: 25))
library;

// Same workflow parser as the CI architecture suites.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'ci_workflow_fixture.dart';
import 'runtime_ci_fixture.dart';
import 'statement_contract_fixture.dart';

const _model = '$contractDir/model';

/// Suites that take their encoder from a C file, so they need no model.
const _fakeEncoderSuites = [crashSuite, rollbackSuite];

/// For runs whose subject is not in those suites.
const _withoutFakeEncoderSuites = {
  crashSuite: Verdict.passes,
  rollbackSuite: Verdict.passes,
};

// ---------------------------------------------------------------------------
// The workflows.

/// Whether [job] runs the whole gate. With an argument the script may do less.
bool _runsGate(CiJob job) => RegExp(
  'bash ${RegExp.escape(runtimeGate)}\\s*\$',
  multiLine: true,
).hasMatch(job.commands);

/// Pipeline jobs that run any of the compiled-server suites.
final _modelFree = ciJobs
    .where((job) => job.workflow == 'pipeline.yml')
    .where(
      (job) => [
        encoderSuite,
        ..._fakeEncoderSuites,
      ].any(withScripts(job.commands).contains),
    )
    .toList();

final _mounted = ciJobs.where(_runsGate).toList();

void _expectModelFreeJobs() => expect(
  _modelFree,
  isNotEmpty,
  reason:
      'No Pipeline job runs the compiled server without a model through a '
      'script of $scriptDirectory',
);

Future<Map<String, String>> _plan(String path) async {
  final result = await Process.start('python3', [
    'scripts/ci_changes.py',
  ], workingDirectory: repo.path);
  result.stdin.writeln(path);
  await result.stdin.close();
  final (output, errors) = await (
    utf8.decodeStream(result.stdout),
    utf8.decodeStream(result.stderr),
  ).wait;
  expect(await result.exitCode, 0, reason: errors);
  return {
    for (final line in const LineSplitter().convert(output))
      line.split('=').first: line.split('=').last,
  };
}

const _events = [
  (event: 'push', fork: false),
  (event: 'pull_request', fork: false),
  (event: 'pull_request', fork: true),
];

const _releases = {
  'build-web': 'web',
  'build-server': 'server_image',
  'deploy-dev': 'deploy',
};

Future<void> _plans() async {
  _expectModelFreeJobs();
  const plans = {
    // Model only: what the library compiles in, and what only checks read.
    '$_model/manifest.json': ['native', 'server_image', 'deploy'],
    '$_model/reference.json': ['native'],
    // Native only.
    'native/statement_encoder/src/lib.rs': ['native', 'server_image', 'deploy'],
    // The gate itself.
    runtimeGate: ['native'],
    // Unrelated.
    'AGENTS.md': <String>[],
    'packages/client/lib/a.dart': ['web', 'deploy'],
  };
  // Each plan takes seconds, so ask for them side by side.
  final results = await plans.keys.map(_plan).wait;
  for (final (index, MapEntry(key: path, value: selected))
      in plans.entries.indexed) {
    final plan = results[index];
    final context = {
      for (final MapEntry(:key, :value) in plan.entries)
        'needs.changes.outputs.$key': value,
    };
    for (final (:event, :fork) in _events) {
      bool starts(CiJob job) => jobStarts(
        job,
        event,
        fork: fork,
        selected: plan['native'] == 'true',
        context: context,
      );
      final reason = '$path on $event, fork=$fork';
      expect(
        {for (final job in _modelFree) starts(job)},
        {selected.contains('native')},
        reason: 'runtime checks for $reason',
      );
      expect(
        [
          for (final MapEntry(key: id, value: output) in _releases.entries)
            if (starts(CiJob('pipeline.yml', id))) output,
        ],
        event == 'push'
            ? selected.where(_releases.containsValue).toList()
            : isEmpty,
        reason: 'releases for $reason',
      );
    }
  }
}

void _noRelease() {
  // Even if the planner asked for everything on a pull request.
  for (final (:event, :fork) in _events.where((e) => e.event != 'push')) {
    for (final id in _releases.keys) {
      expect(
        jobStarts(
          CiJob('pipeline.yml', id),
          event,
          fork: fork,
          context: {
            for (final output in _releases.values)
              'needs.changes.outputs.$output': 'true',
          },
        ),
        isFalse,
        reason: '$id, fork=$fork',
      );
    }
  }
  _expectModelFreeJobs();
  expect(_mounted, isNotEmpty, reason: 'No workflow runs $runtimeGate');
  for (final job in withPrerequisites([..._modelFree, ..._mounted])) {
    expectNoPublish(job, planning: job.planning);
  }
  expect(
    withScripts([..._modelFree, ..._mounted].map((j) => j.commands).join('\n')),
    isNot(
      matches(
        RegExp(
          r'docker\s+(image\s+)?push|docker\s+login|imagetools\s+create|--push\b',
        ),
      ),
    ),
  );
}

void _modelFreeJob() {
  _expectModelFreeJobs();
  for (final job in _modelFree) {
    expectReadOnly(job, checkout: true);
    expect(
      '${job.flow['env']} ${job.job}',
      isNot(
        matches(
          RegExp(
            'secrets[.\\[]|github\\.token|$mount[\'"]?\\s*[:=]|models/encoder',
          ),
        ),
      ),
      reason: '$job',
    );
    for (final step in job.steps) {
      if ('${step['uses']}'.startsWith('actions/checkout@')) {
        expect((step['with'] as YamlMap?)?['persist-credentials'], isFalse);
      }
      if (step['run'] == null) continue;
      expect(step['if'], isNull, reason: '$job must not skip a check');
      expect(step['continue-on-error'] ?? false, isFalse, reason: '$job');
    }
    expect(job.job['continue-on-error'] ?? false, isFalse, reason: '$job');
  }
}

void _verdicts() {
  _expectModelFreeJobs();
  final check = CiJob('pipeline.yml', 'pr-checks');
  final verdict = check.steps.lastWhere((step) => step['run'] != null);
  for (final job in _modelFree) {
    expect(check.needs, contains(job.id));
    final accepted = <String>{};
    for (final selected in [true, false]) {
      for (final result in ['success', 'failure', 'cancelled', 'skipped']) {
        String render(Object? value) => '$value'.replaceAllMapped(
          RegExp(r'\$\{\{\s*needs\.([\w-]+)\.(result|outputs\.native)\s*\}\}'),
          (match) {
            if (match[2] != 'result') return '$selected';
            if (match[1] == job.id) return result;
            // The other native jobs follow the same selection.
            final other = CiJob('pipeline.yml', match[1]!);
            return !selected && '${other.job['if']}'.contains('outputs.native')
                ? 'skipped'
                : 'success';
          },
        );
        final run = runCommand(
          ['bash', '-eo', 'pipefail', '-c', render(verdict['run'])],
          cwd: scratch().path,
          env: {
            for (final MapEntry(:key, :value)
                in (verdict['env'] as YamlMap).entries)
              key as String: render(value),
          },
        );
        if (run.exitCode == 0) accepted.add('selected=$selected $result');
      }
    }
    expect(
      accepted,
      containsAll(['selected=true success', 'selected=false skipped']),
      reason: '$job',
    );
    expect(
      accepted.difference({
        'selected=true success',
        'selected=false skipped',
        'selected=false success',
      }),
      isEmpty,
      reason: '$job',
    );
  }
}

/// Runs what the Pipeline runs. Only the suites with the fake encoder are
/// replaced: the gate's own run below executes them.
Future<void> _modelFreeRun() async {
  _expectModelFreeJobs();
  final commands = {
    for (final job in _modelFree)
      for (final match in RegExp(
        '($scriptDirectory/[\\w.-]+\\.sh)([^\\n;&|)\'"]*)',
      ).allMatches(job.commands))
        if ([
          encoderSuite,
          ..._fakeEncoderSuites,
        ].any(withScripts(match[1]!).contains))
          '${match[1]}${match[2]}'.trim(),
  };
  final suites = <String>{};
  final names = <String>[];
  for (final command in commands) {
    final run = await runScript(
      command,
      command: command.split(RegExp(r'\s+')),
      verdicts: _withoutFakeEncoderSuites,
    );
    expect(run.exitCode, 0, reason: run.output);
    expect(run.enabledCalls, isEmpty);
    expect(run.executed.where((test) => !test.passed), isEmpty);
    suites.addAll(run.suites);
    names.addAll(run.executed.map((test) => test.name));
  }
  expect(suites, containsAll([encoderSuite, ..._fakeEncoderSuites]));
  expect(
    names,
    containsAll([
      'Disabled AOT server runs without a library or bundle',
      'Disabled AOT server finds a Request by keyword',
    ]),
  );
}

void _mountedJob() {
  expect(
    {for (final job in _mounted) job.workflow},
    {'native-validation.yml'},
    reason: 'Workflows that run $runtimeGate',
  );
  for (final job in _mounted) {
    expect(jobStarts(job, 'workflow_dispatch'), isTrue);
    expect(jobStarts(job, 'workflow_dispatch', enabled: false), isFalse);
    expect(
      jobStarts(job, 'workflow_dispatch', repository: 'fork/tentura'),
      isFalse,
    );
    for (final fork in [false, true]) {
      expect(jobStarts(job, 'pull_request', fork: fork), isFalse);
    }
    expect(job.job['continue-on-error'] ?? false, isFalse);

    for (final status in [0, 1, 3]) {
      final tree = scratch();
      final trace = File('${tree.path}/calls')..createSync();
      for (final script in Directory(
        '${repo.path}/$scriptDirectory',
      ).listSync().whereType<File>()) {
        final path = '$scriptDirectory/${script.uri.pathSegments.last}';
        writeExecutable(
          '${tree.path}/$path',
          '#!/bin/bash\necho $path >> "${trace.path}"\n'
              'exit ${path == runtimeGate ? status : 0}\n',
        );
      }
      // Preparation, whose own failure is not the subject.
      writeExecutable(
        '${tree.path}/scripts/ci_codegen.sh',
        '#!/bin/bash\nexit 0\n',
      );
      var exit = 0;
      for (final step in job.steps.where((step) => step['run'] != null)) {
        if ('${step['run']}'.contains(runtimeGate)) {
          expect(step['if'], isNull);
          expect(step['continue-on-error'] ?? false, isFalse);
        }
        if (exit != 0) continue;
        exit = runCommand(
          ['bash', '-eo', 'pipefail', '-c', step['run'] as String],
          cwd: tree.path,
        ).exitCode;
      }
      expect(trace.readAsLinesSync(), contains(runtimeGate));
      expect(exit == 0, status == 0, reason: '$runtimeGate exits $status');
    }
  }
}

// ---------------------------------------------------------------------------
// The gate itself.

void _expectNoEnabledServer(ScriptRun run) =>
    expect(run.enabledCalls, isEmpty, reason: run.output);

Future<void> _missingBundle() async {
  for (final bundle in [null, '${scratch().path}/absent']) {
    final run = await runScript(
      'without a bundle',
      bundle: bundle,
      verdicts: _withoutFakeEncoderSuites,
    );
    expect(run.exitCode, 3, reason: run.output);
    expect(
      const LineSplitter().convert(run.stderr),
      contains(startsWith('unavailable:')),
    );
    _expectNoEnabledServer(run);
    expect(
      run.executed.map((test) => test.name),
      isNot(contains(startsWith('Enabled'))),
    );
    expect(
      run.output,
      isNot(
        matches(
          RegExp(r'\benabled\b[^\n;]*\b(ok|pass(ed)?)\b', caseSensitive: false),
        ),
      ),
    );
  }
}

Future<void> _rejectsBundle(
  String label,
  String culprit,
  void Function(Directory bundle, Directory tree) damage,
) async {
  final bundle = syntheticBundle();
  final tree = treePinning(bundle);
  damage(bundle, tree);
  final run = await runScript(
    label,
    bundle: bundle.path,
    tree: tree,
    verdicts: _withoutFakeEncoderSuites,
    stopAtEnabled: true,
  );
  expect(run.exitCode, isNonZero, reason: run.output);
  expect(run.output, contains(culprit));
  _expectNoEnabledServer(run);
}

void _changeByte(String path) {
  final file = File(path);
  final bytes = file.readAsBytesSync();
  bytes[bytes.length ~/ 2] ^= 1;
  file.writeAsBytesSync(bytes);
}

/// The same bundle is good for one manifest and not for the next.
Future<void> _repinned() async {
  final bundle = syntheticBundle();
  final tree = treePinning(bundle);
  Future<ScriptRun> run() => runScript(
    'pinned bundle',
    bundle: bundle.path,
    tree: tree,
    verdicts: _withoutFakeEncoderSuites,
    stopAtEnabled: true,
  );
  final accepted = await run();
  expect(
    accepted.enabledCalls,
    isNotEmpty,
    reason:
        'An intact bundle must reach the enabled server\n${accepted.output}',
  );

  editManifest(tree, (files) {
    files.last['sha256'] = '0' * 64;
  });
  final rejected = await run();
  expect(rejected.exitCode, isNonZero, reason: rejected.output);
  expect(rejected.output, contains('tokenizer.json'));
  _expectNoEnabledServer(rejected);
}

/// The one complete run, with the mounted model. Its group starts it.
late final ScriptRun _full;
late final Map<String, String> _hashesBefore;

Map<String, String> _bundleHashes() => {
  for (final file in Directory(
    mountedBundle,
  ).listSync(recursive: true).whereType<File>())
    file.path: sha256OfFile(file.path),
};

void _requireBundle() {
  if (!Directory(mountedBundle).existsSync()) {
    fail('unavailable: no model bundle at $mountedBundle');
  }
}

void _passes() {
  expect(_full.exitCode, 0, reason: _full.output);
  final executed = _full.executed;
  expect(executed.where((test) => !test.passed), isEmpty);
  expect(
    [for (final test in executed) test.name],
    containsAll([
      'Disabled AOT server runs without a library or bundle',
      'Disabled AOT server finds a Request by keyword',
      startsWith('Enabled AOT server answers a search by keyword while'),
      startsWith('Enabled AOT server stays healthy and answers by keyword'),
      startsWith('AOT server answers by keyword after a search ended it'),
      startsWith('AOT server returns to its own model version'),
    ]),
  );
  // The total, not only what each suite says about itself.
  final counts = {
    for (final line in _full.lines)
      for (final match in RegExp(
        r'(\d+)\D{0,40}\b(?:tests?|executed)\b|\b(?:tests?|executed)\b\D{0,40}(\d+)',
        caseSensitive: false,
      ).allMatches(line))
        int.parse(match[1] ?? match[2]!),
  };
  expect(counts, contains(executed.length), reason: _full.output);
}

void _identifiesModel() {
  final digest = sha256OfFile('${repo.path}/$_model/manifest.json');
  expect(_full.output, contains('model_sha256=$digest'));
  expect(_full.calls.where((call) => call['fetch'] == true), isEmpty);
  expect(_full.calls.where((call) => call['publish'] == true), isEmpty);
  expect(_full.enabledCalls, isNotEmpty);
  final mounts = [
    for (final call in _full.callsOf('docker'))
      if (call.contains('run') || call.contains('create'))
        for (final arg in call)
          if (arg.contains(mountedBundle)) arg,
  ];
  expect(mounts, isNotEmpty, reason: 'No container received the bundle');
  expect(mounts, everyElement(matches(r'[:,](ro|readonly)(,|$)')));
  expect(_bundleHashes(), _hashesBefore);
  // A verified bundle is still not one that may be distributed.
  expect(contract('model/manifest')['distributionApproved'], isFalse);
}

Future<void> _rejectsVerdict(String suite, Verdict verdict) async {
  final run = await runScript(
    '$suite ${verdict.name}',
    bundle: mountedBundle,
    verdicts: {
      for (final other in [encoderSuite, ..._fakeEncoderSuites])
        other: other == suite ? verdict : Verdict.passes,
    },
  );
  expect(run.suites, contains(suite), reason: run.output);
  expect(run.exitCode, 1, reason: run.output);
}

Future<void> _rejectsAbi() async {
  final run = await runScript(
    'foreign ABI',
    bundle: mountedBundle,
    encoder: foreignEncoderBuild(),
    verdicts: _withoutFakeEncoderSuites,
  );
  expect(run.exitCode, 1, reason: run.output);
  expect(run.output, matches(RegExp(r'\bABI\b', caseSensitive: false)));
  expect(run.output, contains('999'));
}

Future<void> _rejectsWeights(String file) async {
  final image = scratch();
  File('${image.path}/$file').writeAsStringSync('sentinel');
  File('${image.path}/Dockerfile').writeAsStringSync(
    'ARG BASE\nFROM \$BASE\nUSER 0\n'
    'COPY $file /srv/$file\nRUN rm /srv/$file\nUSER 33:33\n',
  );
  final run = await runScript(
    'image with $file',
    bundle: mountedBundle,
    image: image,
    verdicts: {..._withoutFakeEncoderSuites, encoderSuite: Verdict.passes},
  );
  expect(run.exitCode, 1, reason: run.output);
  expect(run.output, contains(file));
}

Future<void> _rejectsDisabledServer(DisabledDefect defect) async {
  final run = await runScript(
    'disabled server ${defect.name}',
    bundle: mountedBundle,
    disabled: defect,
    verdicts: _withoutFakeEncoderSuites,
  );
  expect(run.exitCode, 1, reason: run.output);
  expect(run.output, matches(RegExp('disabled', caseSensitive: false)));
}

// ---------------------------------------------------------------------------
// The release suite and the documentation.

final _documentation = artifact('docs/ci.md').readAsStringSync();

/// Command lines of the documentation, which may be continued.
final Iterable<String> _documentedCommands = RegExp('`+(?:sh|bash)?([^`]+)`+')
    .allMatches(_documentation)
    .expand((match) => match[1]!.replaceAll('\\\n', ' ').split('\n'))
    .map((line) => line.trim());

void _latencySuite() {
  expect(
    artifact('$suiteDirectory/$latencySuite').readAsStringSync(),
    matches(RegExp(r"^@Tags\(\[.*'timing'.*\]\)$", multiLine: true)),
  );
  expect(File('${repo.path}/$runtimeGate').existsSync(), isTrue);
  expect(withScripts(runtimeGate), isNot(contains(latencySuite)));
  for (final job in ciJobs) {
    expect(
      withScripts(job.commands),
      isNot(contains(latencySuite)),
      reason: '$job',
    );
  }
  expect(
    _documentedCommands.where(
      (line) =>
          line.contains(mount) && withScripts(line).contains(latencySuite),
    ),
    isNotEmpty,
    reason: 'docs/ci.md has no command that measures the latency',
  );
}

void _documented() {
  expect(
    _documentedCommands,
    contains(
      allOf(
        contains('$mount='),
        contains('scripts/run_with_test_cleanup.sh -- bash $runtimeGate'),
      ),
    ),
  );
  // The paragraphs next to the command.
  final at = _documentation.indexOf('bash $runtimeGate');
  final near = _documentation.substring(
    (at - 1200).clamp(0, at),
    (at + 1200).clamp(at, _documentation.length),
  );
  for (final (code, meaning) in [
    ('0', 'pass'),
    ('1', 'fail'),
    ('3', 'unavailable'),
  ]) {
    expect(near, matches(RegExp('\\b$code\\b[^\\n\\d]*$meaning')));
  }
}

void main() {
  tearDownAll(deleteRuntimeWorkspace);

  group('Workflows', () {
    test(
      'a model, native or unrelated change starts exactly the runtime checks '
      'and releases it needs',
      _plans,
    );
    test(
      'pull requests and runtime checks never publish or deploy',
      _noRelease,
    );
    test(
      'the Pipeline checks the runtime with a read-only token and without '
      'secrets or a model',
      _modelFreeJob,
    );
    test(
      'PR checks need the selected runtime checks to succeed and allow '
      'unselected ones to be skipped',
      _verdicts,
    );
    test(
      'the Pipeline runs the disabled server and the fake encoder',
      _modelFreeRun,
    );
    test(
      'only an enabled manual run of the owner checks the mounted model, and '
      'it fails when the gate fails or is unavailable',
      _mountedJob,
    );
  });

  group('Runtime gate', () {
    test(
      'reports a missing bundle as unavailable, never as passed',
      _missingBundle,
    );

    group('starts no enabled server for a bundle', () {
      test(
        'with a changed byte',
        () => _rejectsBundle(
          'changed byte',
          'onnx/model_quantized.onnx_data',
          (bundle, _) =>
              _changeByte('${bundle.path}/onnx/model_quantized.onnx_data'),
        ),
      );
      test(
        'of the wrong size',
        () => _rejectsBundle(
          'wrong size',
          'tokenizer.json',
          // The checksum still matches, so only the size can tell.
          (_, tree) => editManifest(tree, (files) {
            final entry = files.singleWhere(
              (file) => file['path'] == 'tokenizer.json',
            );
            entry['size'] = (entry['size']! as int) + 1;
          }),
        ),
      );
      test(
        'without a listed file',
        () => _rejectsBundle(
          'missing file',
          'onnx/model_quantized_acc4.onnx',
          (bundle, _) => File(
            '${bundle.path}/onnx/model_quantized_acc4.onnx',
          ).deleteSync(),
        ),
      );
      test(
        'of another encoder version',
        () => _rejectsBundle('other version', 'encoderVersion', (bundle, _) {
          final file = File('${bundle.path}/bundle.json');
          final versions = jsonDecode(file.readAsStringSync()) as Json;
          file.writeAsStringSync(
            jsonEncode({...versions, 'encoderVersion': 'another-model-v2'}),
          );
        }),
      );
      test('that an earlier manifest pinned', _repinned);
    });

    group('with the mounted model', () {
      setUpAll(() async {
        _requireBundle();
        _hashesBefore = _bundleHashes();
        _full = await runScript('full run', bundle: mountedBundle);
      });
      test(
        'passes every compiled-server suite and prints how many tests ran',
        _passes,
      );
      test(
        'names the verified manifest and leaves the read-only bundle as it was',
        _identifiesModel,
      );
    });

    group('fails', () {
      setUpAll(_requireBundle);
      for (final (suite, verdict) in [
        for (final suite in [encoderSuite, ..._fakeEncoderSuites]) ...[
          (suite, Verdict.fails),
          (suite, Verdict.selectsNothing),
        ],
      ]) {
        test(
          'when $suite ${verdict == Verdict.fails ? 'has a failing test' : 'selects no tests'}',
          () => _rejectsVerdict(suite, verdict),
        );
      }
      test('for an encoder library of another ABI version', _rejectsAbi);
      for (final file in ['tokenizer.json', 'a.onnx', 'a.onnx_data']) {
        test(
          'for an image with $file in a layer that a later layer deletes',
          () => _rejectsWeights(file),
        );
      }
      test(
        'when the disabled server does not start',
        () => _rejectsDisabledServer(DisabledDefect.exits),
      );
      test(
        'when the disabled server loads the encoder library',
        () => _rejectsDisabledServer(DisabledDefect.loadsLibrary),
      );
    });
  });

  group('Release evidence', () {
    test(
      'API latency is measured by a separate suite outside every gate',
      _latencySuite,
    );
    test(
      'the commands, their bundle and their exit codes are documented',
      _documented,
    );
  });
}
