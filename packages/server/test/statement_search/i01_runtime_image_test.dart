@Tags(['repo-files', 'toolchain'])
@Timeout(Duration(minutes: 20))
library;

// Same workflow parser as the CI architecture suites.
// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../support/disposable_pg_target.dart';
import 'encoder_server_fixture.dart';
import 'statement_contract_fixture.dart';

const _script = 'scripts/statement_search/runtime_image.sh';
const _runtimeFile = 'packages/server/Dockerfile.runtime';
const _rootFiles = ['Dockerfile.server', 'packages/server/Dockerfile_build'];
const _crate = 'native/statement_encoder';
const _model = '$contractDir/model';
const _mount = 'TENTURA_ENCODER_DIR';
const _encoder = '/lib/libstatement_encoder.so';
const _onnx = '/lib/libonnxruntime.so.1';
const _bundleInImage = '/models/encoder';
const _abi = [
  'abi_version',
  'open',
  'enqueue',
  'collect',
  'cancel',
  'release',
  'live_results',
  'shutdown',
];
const _sentinels = [
  'packages/server/models/encoder/tokenizer.json',
  'packages/server/models/encoder/onnx/model_quantized_acc4.onnx',
  'packages/server/models/encoder/onnx/model_quantized.onnx_data',
  '$_crate/weights.onnx_data',
];
final _weights = RegExp(
  r'(\.onnx|\.onnx_data|\.safetensors|(^|/)tokenizer\.json)$',
);

// The staging directory of the model README, unless a mount is configured.
final _bundle = repo.uri
    .resolve(Platform.environment[_mount] ?? 'packages/server/models/encoder')
    .toFilePath();

/// Local images of this run. Nothing else uses this repository name.
final _images = 'tentura-runtime-image-test-$pid-${Random().nextInt(1 << 32)}';

/// Kept until the end: the tests share one build.
final Directory _workspace = Directory.systemTemp.createTempSync(
  'runtime-image-',
);

Directory _scratch() => _workspace.createTempSync('case-');

ProcessResult _run(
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

Map<String, String> _environment(Map<String, String> changes) => {
  ...Map.of(Platform.environment)
    ..remove(_mount)
    ..remove('SEMANTIC_SEARCH_ENABLED')
    ..remove('TENTURA_ENCODER_LIBRARY'),
  'LC_ALL': 'C',
  ...changes,
};

/// Like [_run] for the script, which may compile the encoder from scratch.
/// It prints while it waits, or scripts/run_with_test_cleanup.sh would take
/// the silence for a hang; its own limit stays below the @Timeout above.
Future<ProcessResult> _runBuild(
  List<String> command,
  Map<String, String> env,
) async {
  final clock = Stopwatch()..start();
  final process = await Process.start(
    'timeout',
    ['--kill-after=10s', '18m', ...command],
    workingDirectory: repo.path,
    includeParentEnvironment: false,
    environment: _environment(env),
  );
  final progress = Timer.periodic(
    const Duration(minutes: 1),
    (_) => print('$_script: running for ${clock.elapsed.inMinutes} min'),
  );
  try {
    const decoder = Utf8Decoder(allowMalformed: true);
    final (output, errors, exitCode) = await (
      process.stdout.transform(decoder).join(),
      process.stderr.transform(decoder).join(),
      process.exitCode,
    ).wait;
    return ProcessResult(process.pid, exitCode, output, errors);
  } finally {
    progress.cancel();
  }
}

String _text(ProcessResult result) => '${result.stdout}\n${result.stderr}';

String _output(ProcessResult result) {
  expect(result.exitCode, 0, reason: _text(result));
  return '${result.stdout}';
}

void _write(String path, String content, {bool executable = false}) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  if (executable) _output(_run(['chmod', '+x', path]));
}

// ---------------------------------------------------------------------------
// The script, observed through the tools it calls.

/// Forwards to the real engine, but refuses to publish. It keeps each runtime
/// image and its context, which the script may delete, and can replace the
/// image by a derived one before the script looks at it.
const _dockerShim = '''
#!/usr/bin/python3 -I
import json, os, shutil, subprocess, sys
home = os.path.dirname(os.path.abspath(__file__))
with open(home + '/config.json') as file:
    config = json.load(file)
docker, args = config['docker'], sys.argv[1:]
with open(home + '/docker.jsonl', 'a') as log:
    print(json.dumps(args), file=log)
words = [arg for arg in args if not arg.startswith('-')]
if (words[:1] in (['push'], ['login']) or words[1:2] == ['push']
        or words[:2] == ['buildx', 'imagetools'] or '--push' in args):
    sys.exit('this test does not publish')
is_build = words[:1] == ['build'] or words[1:2] == ['build']
if not is_build or not any('Dockerfile.runtime' in arg for arg in args):
    os.execv(docker, [docker, *args])

def values(*names):
    for i, arg in enumerate(args):
        if arg in names:
            yield args[i + 1]
        for name in names:
            if name.startswith('--') and arg.startswith(name + '='):
                yield arg.split('=', 1)[1]

iidfile = next(values('--iidfile'), None)
if iidfile is None:
    iidfile = home + '/iid'
    at = args.index('build') + 1
    args[at:at] = ['--iidfile', iidfile]
index, context = next((i, a) for i, a in reversed(list(enumerate(args))) if os.path.isdir(a))
number = len(os.listdir(home + '/contexts'))
kept = f'{home}/contexts/{number}'
shutil.copytree(context, kept, symlinks=True)
quiet = any(arg in ('-q', '--quiet') for arg in args)
result = subprocess.run([docker, *args], stdout=subprocess.PIPE if quiet else None)
if result.returncode:
    sys.exit(result.returncode)
with open(iidfile) as file:
    image = file.read().strip()
tag = f"{config['images']}:{config['name']}-{number}"
subprocess.run([docker, 'tag', image, tag], check=True)
if config['variant']:
    tags = [part for name in values('-t', '--tag') for part in ('-t', name)]
    subprocess.run([docker, 'build', '--quiet', '--iidfile', iidfile, *tags,
                    '-t', tag + '-variant', '--build-arg', 'BASE=' + tag, config['variant']],
                   check=True, stdout=subprocess.DEVNULL)
    with open(iidfile) as file:
        image = file.read().strip()
with open(home + '/builds.jsonl', 'a') as log:
    print(json.dumps({'image': tag, 'args': args, 'contextIndex': index,
                      'context': kept, 'cwd': os.getcwd()}), file=log)
if quiet:
    print(image)
''';

const _cargoShim = '''
#!/usr/bin/python3 -I
import json, os, sys
home = os.path.dirname(os.path.abspath(__file__))
with open(home + '/config.json') as file:
    cargo = json.load(file)['cargo']
with open(home + '/cargo.jsonl', 'a') as log:
    print(json.dumps({'args': sys.argv[1:], 'cwd': os.getcwd()}), file=log)
os.execv(cargo, [cargo, *sys.argv[1:]])
''';

class _ScriptRun {
  _ScriptRun(this.result, this._tools);

  final ProcessResult result;
  final Directory _tools;

  List<Object?> _log(String name) {
    final file = File('${_tools.path}/$name.jsonl');
    return file.existsSync()
        ? file.readAsLinesSync().map(jsonDecode).toList()
        : [];
  }

  List<List<String>> get dockerCalls => [
    for (final call in _log('docker')) (call! as List<Object?>).cast<String>(),
  ];
  List<Json> get cargoCalls => _log('cargo').cast<Json>();
  List<Json> get builds => _log('builds').cast<Json>();
}

/// Runs the script with the real tools. [variant] is a build context whose
/// Dockerfile derives from the runtime image (build argument BASE).
Future<_ScriptRun> _runScript(
  String name, {
  String? bundle,
  Directory? variant,
}) async {
  final tools = _scratch();
  Directory('${tools.path}/contexts').createSync();
  _write(
    '${tools.path}/config.json',
    jsonEncode({
      'docker': _output(_run(['which', 'docker'])).trim(),
      'cargo': _output(_run(['which', 'cargo'])).trim(),
      'images': _images,
      'name': name,
      'variant': variant?.path,
    }),
  );
  _write('${tools.path}/docker', _dockerShim, executable: true);
  _write('${tools.path}/cargo', _cargoShim, executable: true);
  print('$_script: $name');
  final result = await _runBuild(
    ['bash', _script],
    {
      'PATH': '${tools.path}:${Platform.environment['PATH']}',
      _mount: ?bundle,
    },
  );
  print('$_script: $name: exit ${result.exitCode}');
  return _ScriptRun(result, tools);
}

/// The one full run that the image tests share. Only their group starts it.
late final _ScriptRun _verified;

Future<void> _verifyImage() async {
  for (final tool in ['docker', 'cargo', 'cc', 'readelf', 'python3']) {
    if (_run(['which', tool]).exitCode != 0) {
      fail('unavailable: $tool is required to check the runtime image');
    }
  }
  _verified = await _runScript('verified', bundle: _bundle);
}

/// The build of the final image: the last one that holds a real server, not
/// a small stand-in the script may use to probe the ignore rules. Evaluated on
/// first use.
final Json? _finalBuild = () {
  for (final build in _verified.builds.reversed) {
    final size = _inImage(build['image']! as String, [
      'stat',
      '-c',
      '%s',
      '/tentura',
    ]);
    if (size.exitCode == 0 && int.parse('${size.stdout}'.trim()) > 1000000) {
      return build;
    }
  }
  return null;
}();

Json get _build {
  final build = _finalBuild;
  if (build == null) {
    fail(
      '$_script built no runtime image from $_runtimeFile:\n'
      '${_text(_verified.result)}',
    );
  }
  return build;
}

String get _image => _build['image']! as String;

ProcessResult _inImage(String image, List<String> command) => _run([
  'docker',
  'run',
  '--rm',
  '--pull=never',
  '--network',
  'none',
  '--entrypoint',
  command.first,
  image,
  ...command.skip(1),
]);

/// The two native files of the image, side by side on the host.
Directory _nativeFiles() {
  final into = _scratch();
  final container = _output(
    _run(['docker', 'create', '--pull=never', _image]),
  ).trim();
  try {
    for (final path in [_encoder, _onnx]) {
      _output(
        _run([
          'docker',
          'cp',
          '-L',
          '$container:$path',
          '${into.path}/${path.split('/').last}',
        ]),
      );
    }
  } finally {
    _run(['docker', 'rm', '--force', container]);
  }
  return into;
}

// ---------------------------------------------------------------------------
// Contents of the image.

void _files() {
  for (final path in ['/tentura', '/lib/libsqlite3.so', _encoder, _onnx]) {
    final found = _inImage(_image, ['test', '-s', path]);
    expect(found.exitCode, 0, reason: '$path is missing from the image');
  }
}

Set<String> _exported(String library) => {
  for (final line in const LineSplitter().convert(
    _output(_run(['readelf', '--wide', '--dyn-syms', library])),
  ))
    if (line.trim().split(RegExp(r'\s+')) case [
      _,
      _,
      _,
      _,
      'GLOBAL' || 'WEAK',
      _,
      final section,
      final name,
      ...,
    ] when section != 'UND')
      name.split('@').first,
};

const _versions = '''
import ctypes as c, sys
encoder, onnx = map(c.CDLL, sys.argv[1:])
class OrtApiBase(c.Structure):
    _fields_ = [('GetApi', c.c_void_p), ('GetVersionString', c.CFUNCTYPE(c.c_char_p))]
onnx.OrtGetApiBase.restype = c.POINTER(OrtApiBase)
encoder.statement_encoder_abi_version.restype = c.c_uint32
print(encoder.statement_encoder_abi_version())
print(onnx.OrtGetApiBase().contents.GetVersionString().decode())
''';

void _interface() {
  final directory = _nativeFiles().path;
  final encoder = '$directory/libstatement_encoder.so';
  final symbols = _exported(encoder);
  expect(symbols, containsAll(_abi.map((name) => 'statement_encoder_$name')));
  expect(symbols.where((name) => name.startsWith('fixture_')), isEmpty);
  final versions = _output(
    _run(
      [
        'python3',
        '-I',
        '-c',
        _versions,
        encoder,
        '$directory/libonnxruntime.so.1',
      ],
      env: {'LD_LIBRARY_PATH': directory, 'ORT_DISABLE_TELEMETRY': '1'},
    ),
  ).trim().split('\n');
  final runtime = contract('model/manifest')['runtimeVersion'];
  expect(runtime, '1.32.0');
  expect(versions, ['1', runtime]);
}

bool _newer(String version, List<int> ceiling) {
  final parts = version.split('.').map(int.parse).toList();
  for (var i = 0; i < max(parts.length, ceiling.length); i++) {
    final left = i < parts.length ? parts[i] : 0;
    final right = i < ceiling.length ? ceiling[i] : 0;
    if (left != right) return left > right;
  }
  return false;
}

void _compatibility() {
  for (final path in [_encoder, _onnx]) {
    final linked = _inImage(_image, ['ldd', path]);
    expect(_output(linked), contains('libc.so.6'));
    expect(_text(linked), isNot(contains('not found')), reason: path);
  }
  final directory = _nativeFiles();
  for (final library in directory.listSync()) {
    final required = RegExp(r'\b(GLIBCXX|GLIBC)_([\d.]+)').allMatches(
      _output(_run(['readelf', '--wide', '--version-info', library.path])),
    );
    expect(required, isNotEmpty, reason: library.path);
    for (final need in required) {
      final ceiling = need[1] == 'GLIBC' ? [2, 36] : [3, 4, 30];
      expect(
        _newer(need[2]!, ceiling),
        isFalse,
        reason: '${library.path} needs ${need[0]}',
      );
    }
  }
}

/// Every path any layer ever added, including what a later one deletes.
List<String> _layerFiles(String image) {
  final saved = _scratch();
  _output(_run(['docker', 'save', '-o', '${saved.path}/image.tar', image]));
  _output(_run(['tar', '-xf', 'image.tar'], cwd: saved.path));
  final manifest =
      jsonDecode(File('${saved.path}/manifest.json').readAsStringSync())
          as List<Object?>;
  final layers = (manifest.single! as Json)['Layers']! as List<Object?>;
  final files = [
    for (final layer in layers.cast<String>())
      ...const LineSplitter().convert(
        _output(_run(['tar', '-tf', layer], cwd: saved.path)),
      ),
  ];
  saved.deleteSync(recursive: true);
  return files;
}

void _layers() {
  final files = _layerFiles(_image);
  // The listing really covers the application layers.
  expect(files, contains(endsWith('tentura')));
  expect(files, contains(endsWith('lib/libstatement_encoder.so')));
  expect(files.where(_weights.hasMatch), isEmpty);
}

// ---------------------------------------------------------------------------
// Build contexts.

void _copyIfPresent(String from, String to) {
  final file = File(from);
  if (file.existsSync()) {
    File(to).parent.createSync(recursive: true);
    file.copySync(to);
  }
}

/// What a build with the Dockerfile at [dockerfile] could copy from
/// [context]: the ignore rules that apply to that path are the real ones.
List<String> _visibleContext(String context, String dockerfile) {
  _write(dockerfile, 'FROM scratch\nCOPY . /context/\n');
  final tag = '$_images:context-${Random().nextInt(1 << 32)}';
  _output(
    _run(['docker', 'build', '--quiet', '-t', tag, '-f', dockerfile, context]),
  );
  return [
    for (final path in _layerFiles(tag))
      if (path.startsWith('context/')) path.substring('context/'.length),
  ];
}

void _rootContexts() {
  const needed = [
    '$_crate/Cargo.lock',
    '$_crate/Cargo.toml',
    '$_crate/build.rs',
    '$_crate/src/lib.rs',
    '$_crate/src/ffi.rs',
    '$_model/manifest.json',
  ];
  for (final dockerfile in _rootFiles) {
    final tree = _scratch().path;
    for (final path in ['.dockerignore', '$dockerfile.dockerignore']) {
      _copyIfPresent('${repo.path}/$path', '$tree/$path');
    }
    for (final path in needed) {
      artifact(path);
      _copyIfPresent('${repo.path}/$path', '$tree/$path');
    }
    for (final path in _sentinels) {
      _write('$tree/$path', 'sentinel');
    }
    final visible = _visibleContext(tree, '$tree/$dockerfile');
    expect(visible, containsAll(needed), reason: dockerfile);
    expect(visible.where(_weights.hasMatch), isEmpty, reason: dockerfile);
  }
}

void _runtimeContext() {
  final build = _build;
  ProcessResult rebuild(String name, String context) {
    final args = (build['args']! as List<Object?>).cast<String>().toList();
    args[build['contextIndex']! as int] = context;
    // Same build arguments, so that the package layer comes from the cache.
    // The engine takes the last --iidfile, and an extra tag.
    args.insertAll(args.indexOf('build') + 1, ['-t', '$_images:$name']);
    for (final (index, arg) in args.indexed) {
      final iid = '${_scratch().path}/iid';
      // The script's own tag would outlive both.
      if (arg == '-t' || arg == '--tag') args[index + 1] = '$_images:$name';
      if (arg.startsWith('--tag=')) args[index] = '--tag=$_images:$name';
      if (arg == '--iidfile') args[index + 1] = iid;
      if (arg.startsWith('--iidfile=')) args[index] = '--iidfile=$iid';
    }
    return _run(['docker', ...args], cwd: build['cwd']! as String);
  }

  String cleanContext() {
    final context = _scratch().path;
    _output(_run(['cp', '-a', '${build['context']}/.', context]));
    return context;
  }

  _output(rebuild('clean-context', cleanContext()));

  final probe = '${_scratch().path}/Dockerfile.runtime';
  _copyIfPresent(
    '${repo.path}/$_runtimeFile.dockerignore',
    '$probe.dockerignore',
  );
  // Whether the build went through with [weights] in its context. If it did,
  // it must have seen none of them.
  bool accepts(String name, List<String> weights) {
    final context = cleanContext();
    for (final path in weights) {
      _write('$context/$path', 'sentinel');
    }
    final result = rebuild(name, context);
    // 124 and 137: stopped by the time limit, which refuses nothing.
    expect(result.exitCode, isNot(isIn([124, 137])), reason: _text(result));
    final accepted = result.exitCode == 0;
    if (accepted) {
      final layers = _layerFiles('$_images:$name');
      expect(layers, contains(endsWith('tentura')));
      expect(layers.where(_weights.hasMatch), isEmpty, reason: '$weights');
      final visible = _visibleContext(context, probe);
      expect(visible, contains(endsWith('/tentura')));
      expect(visible.where(_weights.hasMatch), isEmpty, reason: '$weights');
    }
    Directory(context).deleteSync(recursive: true);
    return accepted;
  }

  const weights = [
    ..._sentinels,
    'models/encoder/tokenizer.json',
    'models/encoder/onnx/model_quantized_acc4.onnx',
    'models/encoder/onnx/model_quantized.onnx_data',
  ];
  if (accepts('polluted-context', weights)) return;
  // The build may refuse weights instead of omitting them. One refused file
  // must not hide another that would get in, and the weights have to be the
  // reason: without them the same context still builds.
  for (final (index, path) in weights.indexed) {
    accepts('polluted-context-$index', [path]);
  }
  _output(rebuild('clean-context-again', cleanContext()));
}

// ---------------------------------------------------------------------------
// Staging.

void _lockedStaging() {
  expect(_image, isNotEmpty);
  final builds = _verified.cargoCalls.where(
    (call) => (call['args']! as List<Object?>).any(
      (arg) => arg == 'build' || arg == 'rustc',
    ),
  );
  expect(builds, isNotEmpty, reason: '$_script compiled no encoder');
  final copy = _scratch().path;
  for (final path in ['$_crate/src', '$_crate/tests', _model]) {
    Directory('$copy/$path').parent.createSync(recursive: true);
    _output(_run(['cp', '-R', path, '$copy/$path']));
  }
  for (final name in ['build.rs', 'Cargo.toml', 'Cargo.lock']) {
    artifact('$_crate/$name').copySync('$copy/$_crate/$name');
  }
  final manifest = File('$copy/$_crate/Cargo.toml');
  final original = manifest.readAsStringSync();
  final drifted = original.replaceFirst(
    RegExp(r'tokenizers = \{ version = "[^"]+"'),
    'tokenizers = { version = "=0.23.1"',
  );
  expect(drifted, isNot(original));
  manifest.writeAsStringSync(drifted);
  final lock = File('$copy/$_crate/Cargo.lock');
  final before = lock.readAsStringSync();
  String moved(String text) => text.replaceAll(repo.path, copy);
  for (final build in builds) {
    final args = (build['args']! as List<Object?>).cast<String>();
    expect(args, anyElement(isIn(['--release', '-r'])), reason: '$args');
    final cwd = moved(build['cwd']! as String);
    Directory(cwd).createSync(recursive: true);
    final result = _run(
      ['cargo', ...args.map(moved)],
      cwd: cwd,
      env: {'CARGO_TARGET_DIR': '$copy/target', 'CARGO_NET_OFFLINE': 'true'},
    );
    expect(result.exitCode, isNonZero, reason: '$args accepted a stale lock');
    expect(
      _text(result),
      matches('--locked|failed to select a version for .*tokenizers'),
    );
    expect(lock.readAsStringSync(), before);
  }
}

/// [text] with the repository scripts it runs, directly or through another.
String _withScripts(String text) {
  final seen = <String>{};
  final all = StringBuffer(text);
  final pending = [text];
  while (pending.isNotEmpty) {
    for (final match in RegExp(
      r'scripts/[\w./-]+\.(?:sh|py)',
    ).allMatches(pending.removeLast())) {
      final file = File('${repo.path}/${match[0]}');
      if (!seen.add(match[0]!) || !file.existsSync()) continue;
      final source = file.readAsStringSync();
      all.writeln(source);
      pending.add(source);
    }
  }
  return '$all';
}

void _expectLockedEncoderBuild(String commands, String owner) {
  final all = _withScripts(commands);
  expect(all, contains(_crate), reason: '$owner does not build the encoder');
  expect(
    all,
    matches(RegExp(r'\bcargo\s+(\+\S+\s+)?(build|rustc)\b')),
    reason: owner,
  );
  expect(all, contains('--locked'), reason: owner);
  expect(all, contains('--release'), reason: owner);
}

void _finalStages() {
  for (final dockerfile in [_runtimeFile, ..._rootFiles]) {
    final text = artifact(
      dockerfile,
    ).readAsStringSync().replaceAll(RegExp(r'\\\n'), ' ');
    final stage = text.substring(
      text.lastIndexOf(RegExp(r'^FROM\s', multiLine: true)),
    );
    final targets = <String>{};
    for (final copy in RegExp(
      r'^COPY\s+(.+)$',
      multiLine: true,
    ).allMatches(stage)) {
      final paths = copy[1]!
          .trim()
          .split(RegExp(r'\s+'))
          .where((word) => !word.startsWith('--'))
          .toList();
      final target = paths.removeLast();
      for (final source in paths) {
        targets.add(
          target.endsWith('/') ? '$target${source.split('/').last}' : target,
        );
      }
    }
    expect(targets, containsAll([_encoder, _onnx]), reason: dockerfile);
    // The task assumes that the image, not its caller, supplies both: without
    // them the published images could not enable search by meaning.
    expect(
      stage,
      allOf(
        matches(RegExp('TENTURA_ENCODER_LIBRARY[= ]"?$_encoder\\b')),
        matches(RegExp(r'ORT_DISABLE_TELEMETRY[= ]"?1\b')),
      ),
      reason: '$dockerfile must supply the library defaults',
    );
    if (dockerfile != _runtimeFile) _expectLockedEncoderBuild(text, dockerfile);
  }
}

// ---------------------------------------------------------------------------
// The running image.

class _Container {
  _Container(this.id, this.port);

  final String id;
  final int port;

  String get logs => _text(_run(['docker', 'logs', id]));

  ProcessResult exec(List<String> command, {String? user}) => _run([
    'docker',
    'exec',
    if (user != null) ...['--user', user],
    id,
    ...command,
  ]);

  /// Null until the server listens.
  Future<String?> _semanticState() async {
    final client = HttpClient();
    try {
      final request = await client.get('127.0.0.1', port, '/health');
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      expect(response.statusCode, 200, reason: '$body\n$logs');
      final health = jsonDecode(body) as Json;
      return (health['semantic']! as Json)['state']! as String;
    } on SocketException {
      return null;
    } on HttpException {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Every answer on the way has to be HTTP 200 and one of [before].
  Future<void> awaitState(
    String state, {
    List<String> before = const [],
  }) async {
    final clock = Stopwatch()..start();
    String? last;
    while (clock.elapsed < const Duration(minutes: 2)) {
      last = await _semanticState();
      if (last == state) return;
      if (last != null) expect(before, contains(last), reason: logs);
      final running = _output(
        _run(['docker', 'inspect', '-f', '{{.State.Running}}', id]),
      ).trim();
      if (running != 'true') fail('The server exited.\n$logs');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    fail('/health stayed $last instead of $state.\n$logs');
  }

  /// `status`, `maps` and `environ` of the server, as its own user sees them.
  String server(String file) {
    final script =
        'for p in /proc/[0-9]*; do '
        r'[ "$(readlink "$p/exe")" = /tentura ] || continue; '
        'tr "\\0" "\\n" < "\$p/$file" || exit 1; done';
    final result = exec(['sh', '-c', script]);
    final output = _output(result);
    expect(output.trim(), isNotEmpty, reason: 'No /tentura process.\n$logs');
    return output;
  }

  void expectWebUser() {
    final status = server('status');
    for (final kind in ['Uid', 'Gid']) {
      final ids = RegExp('^$kind:(.*)\$', multiLine: true)
          .allMatches(status)
          .expand((match) => match[1]!.trim().split(RegExp(r'\s+')))
          .toSet();
      expect(ids, {'33'}, reason: '$kind of /tentura');
    }
  }
}

Future<_Container> _start(
  DisposablePgTarget target, {
  Map<String, String> settings = const {},
  String? bundle,
}) async {
  final image = _image;
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  final database = target.databaseEnv;
  // Neither a user nor a library path: the image has to supply both.
  final id = _output(
    _run([
      'docker',
      'run',
      '--detach',
      '--pull=never',
      '--network',
      'host',
      if (bundle != null) ...['--volume', '$bundle:$_bundleInImage:ro'],
      for (final MapEntry(:key, :value) in {
        'ENVIRONMENT': 'dev',
        'SERVER_NAME': 'http://127.0.0.1',
        'IMAGE_SERVER': 'http://127.0.0.1',
        'HOST': '127.0.0.1',
        'PORT': '$port',
        'WORKERS_COUNT': '1',
        'TASK_DELAY': '3600',
        'POSTGRES_HOST': database.pgHost,
        'POSTGRES_PORT': '${database.pgPort}',
        'POSTGRES_DBNAME': database.pgDatabase,
        'POSTGRES_USERNAME': database.pgUsername,
        'POSTGRES_PASSWORD': database.pgPassword,
        ...settings,
      }.entries) ...['--env', '$key=$value'],
      image,
    ]),
  ).trim();
  addTearDown(() => _run(['docker', 'rm', '--force', id]));
  return _Container(id, port);
}

const _enabled = {
  'SEMANTIC_SEARCH_ENABLED': 'true',
  _mount: _bundleInImage,
};

Future<void> _disabledImage(DisposablePgTarget target) async {
  final running = await _start(target);
  await running.awaitState('disabled');
  running.expectWebUser();
  expect(
    running.server('maps'),
    allOf(
      contains('/tentura'),
      isNot(matches('statement_encoder|onnxruntime')),
    ),
  );
}

Future<void> _enabledImage(DisposablePgTarget target) async {
  if (!Directory(_bundle).existsSync()) {
    fail('unavailable: $_mount is not a directory: $_bundle');
  }
  final running = await _start(target, settings: _enabled, bundle: _bundle);
  await running.awaitState('ready', before: ['unavailable']);
  running.expectWebUser();
  final mapped = running.server('maps').split('\n');
  // /lib is a link to /usr/lib in the base image.
  for (final library in [_encoder, _onnx]) {
    expect(mapped, contains(matches(RegExp(' (/usr)?$library\$'))));
  }
  expect(
    running.server('environ').split('\n'),
    contains('ORT_DISABLE_TELEMETRY=1'),
  );
  // Root too: the mount refuses, not only the file permissions.
  for (final user in [null, '0']) {
    final write = running.exec([
      'touch',
      '$_bundleInImage/written',
    ], user: user);
    expect(write.exitCode, isNonZero);
    expect(_text(write), contains('Read-only file system'));
  }
}

Future<void> _imageWithoutMount(DisposablePgTarget target) async {
  final running = await _start(target, settings: _enabled);
  await running.awaitState('degraded', before: ['unavailable']);
  running.expectWebUser();
}

// ---------------------------------------------------------------------------
// The script's verdict.

void _success() {
  final run = _verified;
  expect(run.result.exitCode, 0, reason: _text(run.result));
  expect(_image, isNotEmpty);
  final calls = run.dockerCalls;
  for (final call in calls) {
    final words = call.where((arg) => !arg.startsWith('-')).take(2);
    expect(words, isNot(anyElement(isIn(['push', 'login', 'imagetools']))));
    expect(call, isNot(contains('--push')));
  }
  final mounts = [
    for (final call in calls)
      if (call.contains('run') || call.contains('create'))
        for (final arg in call)
          if (RegExp(
            '(:|target=|dst=|destination=)$_bundleInImage(\$|[:,/])',
          ).hasMatch(arg))
            arg,
  ];
  expect(mounts, isNotEmpty, reason: 'No container received the bundle');
  expect(mounts, everyElement(matches(r'[:,](ro|readonly)(,|$)')));
}

void _expectUnavailable(ProcessResult result, String prerequisite) {
  final output = _text(result);
  expect(result.exitCode, 3, reason: output);
  expect(
    const LineSplitter().convert(output),
    contains(allOf(startsWith('unavailable:'), contains(prerequisite))),
  );
  expect(
    output,
    isNot(
      matches(
        RegExp(r'\benabled\b[^\n;]*\b(ok|pass(ed)?)\b', caseSensitive: false),
      ),
    ),
  );
}

void _missingBundle() {
  final scratch = _scratch().path;
  _write('$scratch/file', '');
  for (final bundle in [null, '$scratch/absent', '$scratch/file']) {
    _expectUnavailable(
      _run(['bash', _script], env: {_mount: ?bundle}),
      _mount,
    );
  }
}

void _missingDocker() {
  final bundle = Directory(_bundle).existsSync() ? _bundle : _scratch().path;

  // Every tool of this host except the engine's client.
  final tools = _scratch().path;
  for (final directory in Platform.environment['PATH']!.split(':')) {
    if (directory.isEmpty || !Directory(directory).existsSync()) continue;
    for (final tool in Directory(directory).listSync()) {
      final link = Link(
        '$tools/${tool.uri.pathSegments.lastWhere(
          (part) => part.isNotEmpty,
        )}',
      );
      if (link.path != '$tools/docker' && !link.existsSync()) {
        link.createSync(tool.absolute.path);
      }
    }
  }
  _expectUnavailable(
    _run(['bash', _script], env: {'PATH': tools, _mount: bundle}),
    'ocker',
  );

  final bin = _scratch().path;
  _write(
    '$bin/docker',
    '#!/bin/bash\necho "Cannot connect to the daemon" >&2\nexit 1\n',
    executable: true,
  );
  _expectUnavailable(
    _run(
      ['bash', _script],
      env: {
        'PATH': '$bin:${Platform.environment['PATH']}',
        _mount: bundle,
      },
    ),
    // The line starts in lower case and may say "Docker" or "docker".
    'ocker',
  );
}

/// The script must reject an image that differs from the verified one only by
/// [instructions].
Future<void> _rejects(
  String name,
  String instructions, {
  void Function(String directory)? prepare,
}) async {
  expect(_verified.result.exitCode, 0, reason: _text(_verified.result));
  final variant = _scratch();
  _write(
    '${variant.path}/Dockerfile',
    'ARG BASE\nFROM \$BASE\nUSER 0\n$instructions\nUSER 33:33\n',
  );
  prepare?.call(variant.path);
  final run = await _runScript(name, bundle: _bundle, variant: variant);
  expect(run.builds, isNotEmpty, reason: _text(run.result));
  expect(run.result.exitCode, 1, reason: _text(run.result));
}

/// The complete library behind one that adds a test symbol: it still loads,
/// so only a look at the exported symbols can tell.
void _addFixtureSymbol(String directory) {
  final files = _nativeFiles().path;
  final behind = '$directory/libencoder_behind.so';
  File('$files/libstatement_encoder.so').copySync(behind);
  _write('$directory/fixture.c', 'int fixture_hold(void) { return 0; }\n');
  _output(
    _run([
      'cc',
      '-shared',
      '-fPIC',
      '-nostdlib',
      '-o',
      '$directory/libstatement_encoder.so',
      '$directory/fixture.c',
      '-Wl,--no-as-needed',
      '-Wl,--allow-shlib-undefined',
      '-L$directory',
      '-l:libencoder_behind.so',
    ]),
  );
}

// ---------------------------------------------------------------------------
// The pipelines.

Json _workflow(String name) =>
    jsonDecode(
          jsonEncode(
            loadYaml(artifact('.github/workflows/$name').readAsStringSync()),
          ),
        )
        as Json;

Iterable<Json> _steps(Object? job) =>
    ((job! as Json)['steps'] as List<Object?>? ?? []).cast<Json>();

/// A repository with the working tree's build inputs, whatever is committed.
class _KeyRepository {
  _KeyRepository() {
    final listed = _output(
      _run([
        'git',
        'ls-files',
        '-co',
        '--exclude-standard',
        '--',
        '.',
        ':!docs',
        ':!packages/client',
        ':!packages/landing',
      ]),
    );
    _write(
      '$root.files',
      [
        ...const LineSplitter()
            .convert(listed)
            .where(
              (path) =>
                  FileSystemEntity.typeSync(
                    '${repo.path}/$path',
                    followLinks: false,
                  ) !=
                  FileSystemEntityType.notFound,
            ),
        _model,
      ].join('\n'),
    );
    _output(_run(['tar', '-cf', '$root.tar', '-T', '$root.files']));
    _output(_run(['tar', '-xf', '$root.tar', '-C', root]));
    File('$root.tar').deleteSync();
    _write('$root/packages/client/lib/a.dart', '// client\n');
    _git(['init', '--quiet']);
    _commit();
  }

  final String root = _scratch().path;
  late final String _step =
      _steps(
            (_workflow('pipeline.yml')['jobs']! as Json)['changes'],
          ).singleWhere(
            (step) =>
                step['name'] == 'Content keys for the deployable artifacts',
          )['run']!
          as String;

  void _git(List<String> args) => _output(
    _run([
      'git',
      '-c',
      'user.name=Fixture',
      '-c',
      'user.email=fixture@example.invalid',
      '-c',
      'core.hooksPath=/dev/null',
      '-c',
      'commit.gpgsign=false',
      ...args,
    ], cwd: root),
  );

  void _commit() {
    _git(['add', '--all', '--force']);
    _git(['commit', '--quiet', '--message', 'Change']);
  }

  Map<String, String> keys() {
    final output = File('$root.output')..writeAsStringSync('');
    _output(
      _run(
        ['bash', '-c', _step],
        cwd: root,
        env: {'GITHUB_OUTPUT': output.path, 'PYTHONDONTWRITEBYTECODE': '1'},
      ),
    );
    return {
      for (final line in output.readAsLinesSync())
        line.split('=').first: line.split('=').last,
    };
  }

  /// The keys of a commit that changes only [path].
  Map<String, String> keysAfterChanging(String path) {
    final file = File('$root/$path');
    expect(file.existsSync(), isTrue, reason: path);
    file.writeAsStringSync('\n', mode: FileMode.append);
    _commit();
    final changed = keys();
    _git(['reset', '--quiet', '--hard', 'HEAD~1']);
    return changed;
  }
}

void _contentKeys() {
  final repository = _KeyRepository();
  final baseline = repository.keys();
  expect(baseline.keys, containsAll(['server_key', 'web_key']));
  expect(baseline.values, everyElement(isNotEmpty));
  final changed = <String, List<String>>{};
  const paths = {
    '$_crate/src/ffi.rs': ['server_key'],
    '$_crate/src/lib.rs': ['server_key'],
    '$_crate/build.rs': ['server_key'],
    '$_crate/Cargo.toml': ['server_key'],
    '$_crate/Cargo.lock': ['server_key'],
    '$_model/manifest.json': ['server_key'],
    '$_model/reference.json': <String>[],
    'packages/client/lib/a.dart': ['web_key'],
  };
  for (final path in paths.keys) {
    final keys = repository.keysAfterChanging(path);
    changed[path] = [
      for (final name in ['server_key', 'web_key'])
        if (keys[name] != baseline[name]) name,
    ];
  }
  expect(changed, paths);
}

final _publishes = RegExp(
  r'docker\s+(image\s+|manifest\s+)?push|imagetools\s+create|--push\b'
  r'|build-push-action|type=registry|\b(skopeo|crane|podman|buildah)\b',
);

void _publication() {
  final published = <String, Set<String>>{};
  for (final file in Directory(
    '${repo.path}/.github/workflows',
  ).listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    if (!RegExp(r'\.ya?ml$').hasMatch(name)) continue;
    final flow = _workflow(name);
    for (final MapEntry(key: id, value: job)
        in (flow['jobs']! as Json).entries) {
      for (final step in _steps(job)) {
        final variables = {
          ...?flow['env'] as Json?,
          ...?(job! as Json)['env'] as Json?,
        };
        final text = '${step['uses']} ${step['run']} ${step['with']}'
            .replaceAllMapped(
              RegExp(r'\$\{\{\s*env\.(\w+)\s*\}\}'),
              (match) => '${variables[match[1]]}',
            );
        if (!_publishes.hasMatch(text)) continue;
        published
            .putIfAbsent('$name: $id', () => {})
            .addAll(
              RegExp(
                r'\bghcr\.io/[\w-]+/[\w./-]+|\bdocker\.io/[\w./-]+',
              ).allMatches(text).map((match) => match[0]!),
            );
      }
    }
  }
  const server = {'ghcr.io/intersubjective/tentura'};
  expect(published, {
    'pipeline.yml: build-server': server,
    'pipeline.yml: deploy-dev': server,
    'pipeline-prod.yml: build-server': server,
    'builder-image.yml: build': {'ghcr.io/intersubjective/tentura-builder'},
  });

  for (final file in Directory(
    '${repo.path}/.github/actions',
  ).listSync(recursive: true).whereType<File>()) {
    expect(file.readAsStringSync(), isNot(matches(_publishes)));
  }

  // That one image is what carries the library.
  final steps = _steps(
    (_workflow('pipeline.yml')['jobs']! as Json)['build-server'],
  ).toList();
  final push = steps.indexWhere((step) => _publishes.hasMatch('$step'));
  _expectLockedEncoderBuild(
    steps.take(push + 1).map((step) => step['run'] ?? '').join('\n'),
    'pipeline.yml build-server',
  );
}

Future<void> main() async {
  tearDownAll(() {
    final tags = _run([
      'docker',
      'images',
      '--format',
      '{{.Repository}}:{{.Tag}}',
      _images,
    ]);
    final names = const LineSplitter().convert('${tags.stdout}');
    if (names.isNotEmpty) {
      _run(['docker', 'image', 'rm', '--force', ...names]);
    }
    _workspace.deleteSync(recursive: true);
  });

  group('Pipelines', () {
    test(
      'the server image key follows the inputs of the native library only',
      _contentKeys,
    );
    test(
      'the server job builds the library from its lock into the only '
      'published server image',
      _publication,
    );
    test(
      'every server Dockerfile puts the library and its runtime at the same '
      'paths with the same defaults',
      _finalStages,
    );
    test(
      'root build contexts hold the encoder sources but no model weights',
      _rootContexts,
    );
  });

  group('Runtime image check', () {
    test('reports a missing model bundle as unavailable', _missingBundle);
    test('reports a missing Docker engine as unavailable', _missingDocker);
  });

  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_RUNTIME_IMAGE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_runtime_image',
  );
  // Only serving needs PostgreSQL, so its absence must not stop the rest, not
  // even where the profile requires it.
  final noPostgres = await pgSkipReason(target, environment: const {});
  group('Runtime image', () {
    setUpAll(_verifyImage);

    test(
      'passes its own check with a read-only bundle and without publishing',
      _success,
    );
    test('contains the server and its native libraries', _files);
    test(
      'exports the encoder ABI without test symbols on the pinned runtime',
      _interface,
    );
    test('has native libraries that load on its base', _compatibility);
    test('has no model weights in any layer', _layers);
    test(
      'cannot receive model weights from its build context',
      _runtimeContext,
    );
    test(
      'takes the encoder from a release build that refuses lock drift',
      _lockedStaging,
    );

    group(
      'serving',
      () {
        setUpAll(() async {
          if (noPostgres != null) fail(noPostgres);
          final session = await setUpDisposablePgWriter(
            target: target,
            createPgmer2Extension: true,
          );
          addTearDown(() => tearDownDisposablePgWriter(session: session));
          await prepareServerDatabase(session.writer);
        });

        test(
          'runs as UID 33 with search by meaning off and no native library',
          () => _disabledImage(target),
        );
        test(
          'runs as UID 33 and becomes ready with a read-only model mount',
          () => _enabledImage(target),
        );
        test(
          'stays healthy but degraded when enabled without a model mount',
          () => _imageWithoutMount(target),
        );
      },
      tags: ['pg', 'multi-connection'],
      skip: isPgTestsRequired() ? null : noPostgres,
    );

    group('check fails for an image', () {
      test(
        'with weights in a layer that a later layer deletes',
        () => _rejects(
          'deleted-weights',
          'COPY tokenizer.json /srv/tokenizer.json\n'
              'RUN rm /srv/tokenizer.json',
          prepare: (directory) =>
              _write('$directory/tokenizer.json', 'sentinel'),
        ),
      );
      test(
        'whose library exports a test symbol',
        () => _rejects(
          'fixture-symbol',
          'COPY libencoder_behind.so libstatement_encoder.so /lib/',
          prepare: _addFixtureSymbol,
        ),
      );
      test(
        'that searches by meaning unless told otherwise',
        () => _rejects('on-by-default', 'ENV SEMANTIC_SEARCH_ENABLED=true'),
      );
      test(
        'whose default library path is wrong',
        () => _rejects(
          'wrong-library',
          'ENV TENTURA_ENCODER_LIBRARY=/lib/libabsent.so',
        ),
      );
    });
  });
}
