/// Runs `scripts/statement_search/runtime_ci.sh`, or another script there, with
/// the real tools behind recorders that can plant one defect.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'statement_contract_fixture.dart';

const scriptDirectory = 'scripts/statement_search';
const runtimeGate = '$scriptDirectory/runtime_ci.sh';
const mount = 'TENTURA_ENCODER_DIR';
const modelDirectory = '$contractDir/model';

const encoderSuite = 'encoder_aot_smoke.dart';
const crashSuite = 'crash_recovery_aot_smoke.dart';
const rollbackSuite = 'model_rollback_aot_smoke.dart';
const latencySuite = 'field_search_latency_release.dart';
const suiteDirectory = 'packages/server/test/statement_search';

/// The staging directory of the model README, unless a mount is configured.
final mountedBundle = repo.uri
    .resolve(Platform.environment[mount] ?? 'packages/server/models/encoder')
    .toFilePath();

/// Shared by the tests of one file: compiled programs are kept there.
final Directory _workspace = Directory.systemTemp.createTempSync('runtime-ci-');

void deleteRuntimeWorkspace() => _workspace.deleteSync(recursive: true);

Directory scratch() => _workspace.createTempSync('case-');

String sha256OfFile(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();

ProcessResult runCommand(
  List<String> command, {
  String? cwd,
  Map<String, String> env = const {},
}) => Process.runSync(
  'timeout',
  // Below the inactivity limit of scripts/run_with_test_cleanup.sh.
  ['--kill-after=10s', '9m', ...command],
  workingDirectory: cwd ?? repo.path,
  includeParentEnvironment: false,
  environment: _environment(env),
);

String outputOf(ProcessResult result) {
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  return '${result.stdout}';
}

Map<String, String> _environment(Map<String, String> changes) => {
  ...Map.of(Platform.environment)
    ..remove(mount)
    ..remove('SEMANTIC_SEARCH_ENABLED')
    ..remove('TENTURA_ENCODER_LIBRARY')
    ..remove('CARGO_TARGET_DIR'),
  'LC_ALL': 'C',
  'CARGO_NET_OFFLINE': 'true',
  ...changes,
};

void writeExecutable(String path, String source) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(source);
  outputOf(runCommand(['chmod', '+x', path]));
}

/// [text] with the source of every script it names, directly or through
/// another one, however the path is spelled.
String withScripts(String text) {
  final files = {
    for (final file in Directory(
      '${repo.path}/$scriptDirectory',
    ).listSync().whereType<File>())
      file.uri.pathSegments.last: file,
  };
  final all = StringBuffer(text);
  final pending = [text];
  while (pending.isNotEmpty) {
    final source = pending.removeLast();
    for (final name in files.keys.toList()) {
      if (!RegExp('(?<![\\w.-])${RegExp.escape(name)}(?![\\w.-])').hasMatch(
        source,
      )) {
        continue;
      }
      final content = files.remove(name)!.readAsStringSync();
      all.writeln(content);
      pending.add(content);
    }
  }
  return '$all';
}

/// What replaces a suite: a real test run with another verdict.
enum Verdict {
  passes("test('stands in for a suite', () {});"),
  fails("test('stands in for a suite', () => fail('planted failure'));"),
  selectsNothing('');

  const Verdict(this.body);
  final String body;
}

/// What is wrong with the disabled server that the script compiles.
enum DisabledDefect { exits, loadsLibrary }

/// Forwards to the real tools. It keeps compiled programs, so that several
/// runs compile once, and refuses to publish.
const _tool = r'''
#!/usr/bin/python3 -I
import fcntl, hashlib, json, os, re, shutil, subprocess, sys
home = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
tool, args = os.path.basename(__file__), sys.argv[1:]
with open(home + '/config.json') as file:
    config = json.load(file)
real = config['tools'][tool]
bundle = config['bundle']
# The cleanup wrapper has a dart of its own, which runs the next one on PATH.
os.environ['PATH'] = os.pathsep.join(
    entry for entry in os.environ['PATH'].split(os.pathsep)
    if entry != os.path.dirname(os.path.abspath(__file__)))

def record(enabled=False, **more):
    with open(home + '/calls.jsonl', 'a') as log:
        print(json.dumps({'tool': tool, 'args': args, 'enabled': enabled, **more}), file=log)
    if enabled and config['stopAtEnabled']:
        sys.exit('this test ends before the enabled server')

def forward(arguments=args):
    os.execv(real, [real, *arguments])

def option(*names):
    for i, arg in enumerate(args):
        if arg in names:
            return i, 2, args[i + 1]
        for name in names:
            if name.startswith('--') and arg.startswith(name + '='):
                return i, 1, arg.split('=', 1)[1]

def wrap(program):
    os.rename(program, program + '.real')
    defect = {'exits': 'exit 1',
              'loadsLibrary': f"export LD_PRELOAD={config['library']}"}[config['disabled']]
    with open(program, 'w') as file:
        file.write('#!/bin/bash\nif [[ ${SEMANTIC_SEARCH_ENABLED:-} != true ]]; then '
                   + defect + '; fi\nexec "$0.real" "$@"\n')
    os.chmod(program, 0o755)

def compiled():
    at, width, target = option('-o', '--output')
    rest = args[:at] + args[at + width:]
    key = hashlib.sha256(json.dumps(rest).encode()).hexdigest()[:16]
    kept = config['cache'] + '/' + key
    with open(kept + '.lock', 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not os.path.exists(kept):
            code = subprocess.run([real, *rest, '-o', kept]).returncode
            if code:
                sys.exit(code)
    is_directory = os.path.isdir(kept)
    if is_directory:
        shutil.copytree(kept, target, symlinks=True, dirs_exist_ok=True)
    else:
        shutil.copy2(kept, target)
    if config['disabled'] and not any(arg.endswith('bin/tentura.dart') for arg in rest):
        wrap(target if not is_directory else next(
            entry.path for entry in os.scandir(target + '/bundle/bin') if entry.is_file()))

def test():
    suites = [arg for arg in args if arg.endswith('.dart')]
    names = [value for i, value in enumerate(args) if value.startswith(('--name', '--plain-name'))
             or (i and args[i - 1] in ('-n', '-N', '--name', '--plain-name'))]
    enabled = (bool(os.environ.get('TENTURA_ENCODER_DIR'))
               and any(os.path.basename(s) in config['mountedSuites'] for s in suites)
               and not any('Disabled' in name for name in names))
    replaced = {s: config['verdicts'][os.path.basename(s)] for s in suites
                if os.path.basename(s) in config['verdicts']}
    changed, skip = [], False
    for i, arg in enumerate(args):
        if skip:
            skip = False
        elif replaced and arg in ('-n', '-N', '--name', '--plain-name', '-t', '--tags'):
            skip = True
        elif replaced and arg.startswith(('--name=', '--plain-name=', '--tags=')):
            pass
        else:
            changed.append(f"{home}/{replaced[arg]}_test.dart" if arg in replaced else arg)
    # The script may keep a report of its own, and delete it before it ends.
    own = option('--file-reporter')
    report = f'{home}/reports/{os.getpid()}.json'
    if not own:
        changed[1:1] = ['--file-reporter', 'json:' + report]
    record(enabled, report=report, suites=[os.path.basename(s) for s in suites])
    code = subprocess.run([real, *changed]).returncode
    if own and own[2].startswith('json:') and os.path.exists(own[2][5:]):
        shutil.copy2(own[2][5:], report)
    sys.exit(code if code >= 0 else 128 - code)

words = [arg for arg in args if not arg.startswith('-')]
if tool == 'dart':
    if words[:1] == ['test']:
        test()
    record()
    if words[:2] in (['compile', 'exe'], ['build', 'cli']) and option('-o', '--output'):
        compiled()
    else:
        forward()
elif tool == 'cargo':
    record()
    if config['encoder'] and words[:1] == ['build']:
        release = os.environ['CARGO_TARGET_DIR'] + '/release'
        os.makedirs(release, exist_ok=True)
        for library in os.scandir(config['encoder']):
            shutil.copy2(library.path, release)
    else:
        forward()
elif tool in ('curl', 'wget', 'pip', 'pip3'):
    urls = [arg for arg in args if '://' in arg]
    local = urls and all(re.match(r'https?://(127\.0\.0\.1|localhost)[:/]', url) for url in urls)
    record(fetch=not local)
    if not local:
        sys.exit('this test does not download')
    forward()
else:
    publish = (words[:1] in (['push'], ['login'], ['pull']) or words[1:2] == ['push']
               or words[:2] == ['buildx', 'imagetools'] or '--push' in args)
    record(words[:1] in (['run'], ['create']) and (
               'SEMANTIC_SEARCH_ENABLED=true' in ' '.join(args)
               or any(bundle and bundle in arg for arg in args)),
           publish=publish)
    if publish:
        sys.exit('this test does not publish')
    if not (config['image'] and 'build' in words[:2]
            and any('Dockerfile.runtime' in arg for arg in args)):
        forward()
    code = subprocess.run([real, *args]).returncode
    if code:
        sys.exit(code)
    tag = option('-t', '--tag')[2]
    base = config['name'] + ':base'
    subprocess.run([real, 'tag', tag, base], check=True)
    subprocess.run([real, 'build', '--quiet', '-t', tag, '--build-arg', 'BASE=' + base,
                    config['image']], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([real, 'image', 'rm', base], check=True, stdout=subprocess.DEVNULL)
''';

final class ScriptRun {
  ScriptRun._(this.exitCode, this.stdout, this.stderr, this._home);

  final int exitCode;
  final String stdout;
  final String stderr;
  final Directory _home;

  String get output => '$stdout\n$stderr';
  List<String> get lines => const LineSplitter().convert(output);

  late final List<Json> calls = () {
    final file = File('${_home.path}/calls.jsonl');
    return file.existsSync()
        ? [for (final line in file.readAsLinesSync()) jsonDecode(line) as Json]
        : <Json>[];
  }();

  List<List<String>> callsOf(String tool) => [
    for (final call in calls)
      if (call['tool'] == tool) (call['args']! as List<Object?>).cast<String>(),
  ];

  /// Calls that start, or may start, a server with the mounted model.
  List<Json> get enabledCalls => [
    for (final call in calls)
      if (call['enabled'] == true) call,
  ];

  Set<String> get suites => {
    for (final call in calls) ...?(call['suites'] as List<Object?>?)?.cast(),
  };

  /// Every test that ran, by name, with its verdict. Skipped tests are absent.
  late final List<({String name, bool passed})> executed = [
    for (final call in calls)
      if (call['report'] case final String report) ..._results(File(report)),
  ];

  static Iterable<({String name, bool passed})> _results(File report) sync* {
    if (!report.existsSync()) return;
    final names = <Object?, String>{};
    for (final line in report.readAsLinesSync()) {
      final event = jsonDecode(line) as Json;
      if (event['test'] case final Json started) {
        names[started['id']] = started['name']! as String;
      }
      if (event['type'] == 'testDone' &&
          event['hidden'] == false &&
          event['skipped'] == false) {
        yield (
          name: names[event['testID']]!,
          passed: event['result'] == 'success',
        );
      }
    }
  }
}

/// Runs [command], a script of [tree] with its arguments, from the root of that
/// tree. [encoder] is a directory of libraries that the encoder's build yields,
/// and [image] a build context that derives from the runtime image (build
/// argument BASE).
Future<ScriptRun> runScript(
  String label, {
  List<String> command = const [runtimeGate],
  String? bundle,
  Directory? tree,
  Map<String, Verdict> verdicts = const {},
  DisabledDefect? disabled,
  Directory? encoder,
  Directory? image,
  bool stopAtEnabled = false,
}) async {
  final home = scratch();
  Directory('${home.path}/reports').createSync();
  for (final verdict in Verdict.values) {
    File('${home.path}/${verdict.name}_test.dart').writeAsStringSync(
      "import 'package:test/test.dart';\nvoid main() {\n${verdict.body}\n}\n",
    );
  }
  final cache = Directory('${_workspace.path}/compiled')..createSync();
  const tools = ['dart', 'docker', 'cargo', 'curl', 'wget', 'pip', 'pip3'];
  File('${home.path}/config.json').writeAsStringSync(
    jsonEncode({
      'tools': {
        for (final tool in tools)
          tool: '${runCommand(['which', tool]).stdout}'.trim(),
      },
      'bundle': bundle,
      'cache': cache.path,
      'mountedSuites': [encoderSuite, latencySuite],
      'verdicts': {
        for (final MapEntry(:key, :value) in verdicts.entries) key: value.name,
      },
      'disabled': disabled?.name,
      'library': disabled == null
          ? null
          : '${_foreignEncoder.path}/libstatement_encoder.so',
      'encoder': encoder?.path,
      'image': image?.path,
      'name':
          'tentura-runtime-ci-${home.uri.pathSegments.reversed.elementAt(1)}'
              .toLowerCase(),
      'stopAtEnabled': stopAtEnabled,
    }),
  );
  for (final tool in tools) {
    writeExecutable('${home.path}/bin/$tool', _tool);
  }

  final clock = Stopwatch()..start();
  final process = await Process.start(
    'timeout',
    ['--kill-after=10s', '20m', 'bash', ...command],
    workingDirectory: (tree ?? repo).path,
    includeParentEnvironment: false,
    environment: _environment({
      'PATH': '${home.path}/bin:${Platform.environment['PATH']}',
      mount: ?bundle,
      if (encoder != null) 'CARGO_TARGET_DIR': '${home.path}/target',
    }),
  );
  // scripts/run_with_test_cleanup.sh would take a long silence for a hang.
  final progress = Timer.periodic(
    const Duration(minutes: 1),
    (_) => print('$label: running for ${clock.elapsed.inMinutes} min'),
  );
  try {
    const decoder = Utf8Decoder(allowMalformed: true);
    final (output, errors, exitCode) = await (
      process.stdout.transform(decoder).join(),
      process.stderr.transform(decoder).join(),
      process.exitCode,
    ).wait;
    print('$label: exit $exitCode after ${clock.elapsed.inSeconds} s');
    return ScriptRun._(exitCode, output, errors, home);
  } finally {
    progress.cancel();
  }
}

// ---------------------------------------------------------------------------
// Bundles and trees.

/// A small bundle with the names and versions of the real one.
Directory syntheticBundle() {
  final directory = scratch();
  final manifest = contract('model/manifest');
  File('${directory.path}/bundle.json').writeAsStringSync(
    jsonEncode({
      for (final field in ['encoderVersion', 'backgroundVersion'])
        field: manifest[field],
    }),
  );
  for (final entry in rows(manifest, 'files')) {
    File('${directory.path}/${entry['path']}')
      ..createSync(recursive: true)
      ..writeAsStringSync('synthetic ${entry['path']}\n' * 20);
  }
  return directory;
}

/// This repository with a manifest that pins the files of [bundle].
Directory treePinning(Directory bundle) {
  final tree = scratch();
  void link(String path) =>
      Link('${tree.path}/$path').createSync('${repo.path}/$path');
  void linkAll(String directory, Set<String> except) {
    final prefix = directory.isEmpty ? '' : '$directory/';
    Directory('${tree.path}/$directory').createSync(recursive: true);
    for (final entry in Directory('${repo.path}/$directory').listSync()) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!except.contains(name)) link('$prefix$name');
    }
  }

  linkAll('', {'.git', 'docs', 'scripts'});
  linkAll('docs', {'plans'});
  linkAll('docs/plans', {'statement-search'});
  for (final path in ['scripts', contractDir]) {
    outputOf(runCommand(['cp', '-R', path, '${tree.path}/$path']));
  }
  editManifest(tree, (files) {
    for (final entry in files) {
      final file = File('${bundle.path}/${entry['path']}');
      entry['size'] = file.lengthSync();
      entry['sha256'] = sha256OfFile(file.path);
    }
  });
  return tree;
}

void editManifest(Directory tree, void Function(List<Json> files) change) {
  final file = File('${tree.path}/$modelDirectory/manifest.json');
  final manifest = jsonDecode(file.readAsStringSync()) as Json;
  change(rows(manifest, 'files'));
  file.writeAsStringSync(jsonEncode(manifest));
}

// ---------------------------------------------------------------------------
// Libraries.

/// An encoder library whose ABI version is 999. It has the whole interface, no
/// test symbols and no dependency on the CPU runtime.
final Directory _foreignEncoder = () {
  final directory = scratch();
  final source = File('${directory.path}/version.c')
    ..writeAsStringSync('''
#include <stdint.h>
uint32_t statement_encoder_abi_version(void) { return 999; }
uint64_t statement_encoder_live_results(void) { return 0; }
''');
  outputOf(
    runCommand([
      'cc',
      '-fPIC',
      '-Dstatement_encoder_abi_version=unused_version',
      '-Dfixture_vector=unused_vector',
      '$suiteDirectory/crashing_encoder.c',
      '-c',
      '-o',
      '${directory.path}/encoder.o',
    ]),
  );
  outputOf(
    runCommand([
      'cc',
      '-shared',
      '-fPIC',
      '-o',
      '${directory.path}/libstatement_encoder.so',
      '${directory.path}/encoder.o',
      source.path,
      '-lpthread',
      '-lm',
    ]),
  );
  return directory;
}();

/// What the encoder's build would leave if the library had another ABI.
Directory foreignEncoderBuild() {
  final directory = scratch();
  File(
    '${_foreignEncoder.path}/libstatement_encoder.so',
  ).copySync('${directory.path}/libstatement_encoder.so');
  outputOf(
    runCommand([
      'cargo',
      'build',
      '--offline',
      '--locked',
      '--release',
      '--lib',
      '--manifest-path',
      'native/statement_encoder/Cargo.toml',
    ]),
  );
  File(
    '${repo.path}/native/statement_encoder/target/release/libonnxruntime.so.1',
  ).copySync('${directory.path}/libonnxruntime.so.1');
  return directory;
}
