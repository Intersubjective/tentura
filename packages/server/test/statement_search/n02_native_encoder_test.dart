@Tags(['toolchain', 'repo-files'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../support/derived_queries.dart';
import 'statement_contract_fixture.dart';

const _crate = 'native/statement_encoder';
const _manifest = '$_crate/Cargo.toml';
const _locked = ['--locked', '--manifest-path', _manifest];
const _script = 'scripts/statement_search/native_encoder.sh';
const _reference = '$contractDir/model/reference.json';
const _mount = 'TENTURA_ENCODER_DIR';
// The explicitly selected suite may use the local staging directory from
// the model README. The CLI itself must never fall back to that directory.
final _bundle = repo.uri
    .resolve(Platform.environment[_mount] ?? 'packages/server/models/encoder')
    .toFilePath();
final _tolerance = contract('model/reference')['cpuTolerance']! as num;
final _runtime = contract('model/manifest')['runtimeVersion']! as String;

ProcessResult _run(
  List<String> command, {
  String? bundle,
  Map<String, String> env = const {},
}) {
  final environment = Map.of(Platform.environment)
    ..remove(_mount)
    ..remove('TEST_ENCODER_THREAD_LIMIT')
    ..remove('TEST_ENCODER_INPUT_DIR')
    ..remove('TEST_ENCODER_EVIDENCE_DIR')
    ..remove('TENTURA_OBSERVED_JSON');
  return Process.runSync(
    'timeout',
    ['--kill-after=10s', '15m', ...command],
    workingDirectory: repo.path,
    includeParentEnvironment: false,
    environment: {
      ...environment,
      'CARGO_NET_OFFLINE': 'true',
      'LC_ALL': 'C',
      _mount: ?bundle,
      ...env,
    },
  );
}

String _output(ProcessResult result, {int exit = 0}) {
  final report = '${result.stdout}\n${result.stderr}';
  expect(result.exitCode, exit, reason: report);
  return report;
}

Directory _scratch() {
  final dir = Directory.systemTemp.createTempSync('encoder-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

final _unit = _run(['cargo', 'test', ..._locked]);

// Run the actual Rust tests independently of the shell command. An exact
// filter also gives each test its own process (including the VmHWM probe).
ProcessResult _mounted(
  String target,
  String name, {
  String? observed,
  Map<String, String> env = const {},
}) {
  final result = _run(
    [
      'cargo',
      'test',
      ..._locked,
      '--release',
      '--test',
      target,
      '--',
      '--ignored',
      '--exact',
      name,
      '--test-threads=1',
      '--show-output',
    ],
    bundle: _bundle,
    env: {'TENTURA_OBSERVED_JSON': ?observed, ...env},
  );
  _passed(result, name);
  return result;
}

void _passed(ProcessResult result, String name) {
  final output = _output(result);
  expect(output, matches(r'test result: ok\. [1-9]\d* passed;'), reason: name);
  expect(
    output,
    contains('test $name ... ok'),
    reason: 'No passing result for $name',
  );
}

void _comparison(String output) {
  for (final language in ['NL', 'EN', 'RU']) {
    expect(output, contains('$language: queries=1 passages=1 means=1'));
  }
  final matches = RegExp(
    r'maxAbsDiff=(\S+) cpuTolerance=(\S+)',
  ).allMatches(output);
  expect(matches, isNotEmpty, reason: 'No model_manifest.sh comparison report');
  for (final match in matches) {
    expect(double.parse(match[1]!), inInclusiveRange(0, _tolerance));
    expect(double.parse(match[2]!), _tolerance);
  }
}

int _metrics(String output) {
  final runtime = RegExp(r'runtimeVersion=(\S+)').firstMatch(output);
  expect(runtime?[1], _runtime, reason: 'loaded ONNX runtime');
  final peak = RegExp(r'VmHWM:\s+(\d+)\s+kB').firstMatch(output);
  expect(peak, isNotNull, reason: 'Missing native peak resident set');
  final budget = (contract('policy')['encoderRss']! as Json)['value']! as int;
  final bytes = int.parse(peak![1]!) * 1024;
  print('Native VmHWM: $bytes bytes (limit $budget MB), ONNX $_runtime');
  expect(bytes, inInclusiveRange(1, budget * 1000000));
  return bytes;
}

// Discover the real libtest executable via Cargo rather than globbing a
// target directory that can contain old binaries with different hashes.
File _buildProbe() {
  final build = _run([
    'cargo',
    'test',
    ..._locked,
    '--release',
    '--no-run',
    '--test',
    'reference_probe',
    '--message-format=json-render-diagnostics',
  ]);
  _output(build);
  final artifacts = const LineSplitter()
      .convert(build.stdout.toString())
      .map((line) => jsonDecode(line) as Json);
  return File(
    artifacts.singleWhere(
          (row) =>
              row['reason'] == 'compiler-artifact' &&
              (row['target']! as Json)['name'] == 'reference_probe' &&
              row['executable'] != null,
        )['executable']!
        as String,
  );
}

List<String> _listing() =>
    Directory(_bundle).listSync(recursive: true, followLinks: false).map((
      entry,
    ) {
      final stat = entry.statSync();
      return '${entry.path} ${stat.size} ${stat.modified}';
    }).toList()..sort();

void _offline() {
  final probe = _buildProbe();
  final release = probe.parent.parent;
  final temp = _scratch();
  final inputs = temp.createTempSync('inputs-');
  final model = Directory('${inputs.path}/model')..createSync();
  final output = temp.createTempSync('output-');
  final texts = contract('model/reference');
  for (final kind in ['queries', 'passages']) {
    for (final row in rows(texts, kind)) {
      row
        ..remove('vector')
        ..remove('mean');
    }
  }
  File('${model.path}/reference.json').writeAsStringSync(jsonEncode(texts));
  for (final name in [
    'policy.json',
    'model/background.json',
    'model/manifest.json',
  ]) {
    artifact('$contractDir/$name').copySync('${inputs.path}/$name');
  }
  final before = _listing();
  final result = _run([
    'bwrap',
    '--unshare-net',
    '--die-with-parent',
    '--clearenv',
    for (final path in ['/usr', '/lib', '/lib64']) ...['--ro-bind', path, path],
    '--dev',
    '/dev',
    '--proc',
    '/proc',
    '--tmpfs',
    '/tmp',
    '--dir',
    '/home/empty',
    '--setenv',
    'HOME',
    '/home/empty',
    '--ro-bind',
    release.path,
    '/native',
    '--ro-bind',
    inputs.path,
    '/inputs',
    '--ro-bind',
    _bundle,
    '/model',
    '--bind',
    output.path,
    '/output',
    '--setenv',
    _mount,
    '/model',
    '--setenv',
    'TEST_ENCODER_INPUT_DIR',
    '/inputs/model',
    '--setenv',
    'TENTURA_OBSERVED_JSON',
    '/output/observed.json',
    '--setenv',
    'LD_LIBRARY_PATH',
    '/native:/native/deps',
    '--chdir',
    '/home/empty',
    '--',
    '/native/deps/${probe.uri.pathSegments.last}',
    '--ignored',
    '--test-threads=1',
    '--show-output',
  ]);
  expect(_listing(), before);
  _passed(result, _memoryTest);
  _metrics(_output(result));
  // The sandbox received inputs only. Compare the output on the host,
  // where model_manifest.sh has the original reference vectors and means.
  _compareObserved('${output.path}/observed.json');
}

bool _newer(String version, List<int> ceiling) {
  final parts = version.split('.').map(int.parse).toList();
  for (var i = 0; i < parts.length || i < ceiling.length; i++) {
    final left = i < parts.length ? parts[i] : 0;
    final right = i < ceiling.length ? ceiling[i] : 0;
    if (left != right) return left > right;
  }
  return false;
}

// Inspect the exported version of each shipped runtime too: a probe could
// otherwise load a different installation and report its version instead.
const _loadLibrary = '''
import ctypes as c, os, sys
lib = c.CDLL(sys.argv[1])
if os.path.basename(sys.argv[1]).startswith('libonnxruntime.so'):
    class OrtApiBase(c.Structure):
        _fields_ = [('GetApi', c.c_void_p), ('GetVersionString', c.CFUNCTYPE(c.c_char_p))]
    lib.OrtGetApiBase.restype = c.POINTER(OrtApiBase)
    print(lib.OrtGetApiBase().contents.GetVersionString().decode())
''';

void _linkage() {
  _output(_run(['cargo', 'build', ..._locked, '--release', '--lib']));
  final release = _buildProbe().parent.parent;
  final dirs = [release, Directory('${release.path}/deps')];
  final env = {'LD_LIBRARY_PATH': dirs.map((d) => d.path).join(':')};
  final encoder = '${release.path}/libstatement_encoder.so';
  final linked = _output(_run(['ldd', encoder], env: env));
  final libraries = {
    encoder,
    for (final path in RegExp(
      r'(/\S*/libonnxruntime\S*\.so\S*)',
    ).allMatches(linked))
      File(path[1]!).resolveSymbolicLinksSync(),
    for (final dir in dirs)
      for (final file in dir.listSync())
        if (RegExp(r'/libonnxruntime[^/]*\.so(?:\.|$)').hasMatch(file.path))
          file.resolveSymbolicLinksSync(),
  };
  for (final lib in libraries) {
    final elf = _output(
      _run(['readelf', '--wide', '--file-header', '--version-info', lib]),
    );
    expect(elf, matches(r'Class:\s+ELF64'), reason: lib);
    expect(elf, matches(r'Type:\s+DYN\b'), reason: lib);
    expect(
      elf,
      matches(r'Machine:\s+Advanced Micro Devices X86-64'),
      reason: lib,
    );
    final symbols = RegExp(r'\b(GLIBCXX|GLIBC)_([\d.]+)').allMatches(elf);
    for (final symbol in symbols) {
      final ceiling = symbol[1] == 'GLIBC' ? [2, 36] : [3, 4, 30];
      expect(
        _newer(symbol[2]!, ceiling),
        isFalse,
        reason: '$lib needs ${symbol[0]}',
      );
    }
    final links = lib == encoder
        ? linked
        : _output(_run(['ldd', lib], env: env));
    expect(links, isNot(contains('not found')), reason: '$lib: $links');
    final loaded = _run(['python3', '-I', '-c', _loadLibrary, lib], env: env);
    _output(loaded);
    if (lib.contains('/libonnxruntime.so')) {
      expect(loaded.stdout.toString().trim(), _runtime, reason: lib);
    }
  }
  _metrics(_probeOutput());
}

String _git(List<String> args) {
  final result = _run(['git', ...args]);
  _output(result);
  return result.stdout.toString().trimRight();
}

// The actual starting revision, not the parent of the commit adding Cargo.toml.
// A delivery can span several commits. Once a later task has landed, stop at
// the final encoder landing so later image and workflow work stays independent.
const _deliveryBase = '5cc20fc8a29b6acd852ae3c69c1339ead28c002d';

void _delivery() {
  final landing = _git([
    'log',
    '-1',
    '--format=%H',
    r'--grep=^tentura-g1sp1\.20:',
    '$_deliveryBase..HEAD',
  ]);
  final current = landing.isEmpty || landing == _git(['rev-parse', 'HEAD']);
  final changed = _git([
    'diff',
    '--name-only',
    '--no-renames',
    _deliveryBase,
    if (!current) landing,
    '--',
  ]);
  final untracked = current
      ? _git(['ls-files', '-z', '--others', '--exclude-standard']).split('\x00')
      : <String>[];
  final outOfScope = RegExp(
    r'(^|/)(Dockerfile[^/]*|(?:docker-)?compose[^/]*\.ya?ml)$|^\.github/workflows/|^packages/server/(lib|bin)/',
  );
  expect(
    [
      ...const LineSplitter().convert(changed),
      ...untracked,
    ].where(outOfScope.hasMatch),
    isEmpty,
  );
  // Before the patch is recorded, include files that Git will add. Once
  // landed, a locally generated lockfile cannot substitute for a tracked one.
  final tracked = _git(['ls-files', '-z']).split('\x00');
  final delivered = {...tracked, if (landing.isEmpty) ...untracked};
  expect(
    delivered.contains('$_crate/Cargo.lock'),
    isTrue,
    reason: 'The native build must ship its dependency lock',
  );
  final forbidden = RegExp(
    r'(^|/)target/|\.onnx(_data)?$|\.safetensors$|(^|/)tokenizer\.json$|^native/.*\.(so(\.\d+)*|rlib|o|a)$',
  );
  expect(delivered.where(forbidden.hasMatch), isEmpty);
  final result = _run([
    'cargo',
    'metadata',
    ..._locked,
    '--format-version=1',
    '--no-deps',
  ]);
  _output(result);
  final metadata = jsonDecode(result.stdout.toString()) as Json;
  final targets = rows(
    metadata,
    'packages',
  ).expand((pkg) => rows(pkg, 'targets'));
  final kinds = targets.expand((target) => target['kind']! as List<Object?>);
  expect(kinds, contains('cdylib'));
  expect(kinds, isNot(contains('bin')));
}

const _memoryTest =
    'fresh_process_encodes_the_reference_within_the_resident_memory_budget';

const _mountedTests = {
  'tokenization': (
    'real_model',
    'prompted_token_ids_and_mixed_script_vector_match_the_tokenizer',
  ),
  'truncation': (
    'real_model',
    'truncation_counts_the_prompt_and_special_tokens_and_discards_the_suffix',
  ),
  'empty': (
    'real_model',
    'empty_text_encodes_the_prompt_and_empty_batches_stay_empty',
  ),
  'scores': (
    'real_model',
    'ordered_batches_reproduce_vectors_means_and_all_centered_scores',
  ),
  'bundle-errors': (
    'real_model',
    'bundle_errors::bad_bundles_return_path_errors_and_do_not_poison_later_loads',
  ),
  'sessions': (
    'real_model',
    'independent_instances_reuse_one_session_and_tokenizer_after_a_move',
  ),
  'zero-threads': ('real_model', 'zero_threads_is_a_configuration_error'),
  'workers': (
    'resource_limits',
    'default_and_explicit_limits_bound_tokenizer_and_runtime_workers',
  ),
};

void _compareObserved(String path) {
  expect(
    File(path).existsSync(),
    isTrue,
    reason: 'Missing native observations: $path',
  );
  _comparison(
    _output(
      _run([
        'bash',
        'scripts/statement_search/model_manifest.sh',
        '--compare',
        path,
      ]),
    ),
  );
}

String _probeOutput() {
  final path = '${_scratch().path}/observed.json';
  final result = _mounted('reference_probe', _memoryTest, observed: path);
  _compareObserved(path);
  return _output(result);
}

// Script integration is distinct from the direct library checks above.
// A transcript alone cannot show whether the ignored tests executed: they
// leave per-case receipts and a copy of the actual inference output here.
void _scriptRunsMountedTests() {
  final evidence = _scratch();
  final result = _run(
    ['bash', _script],
    bundle: _bundle,
    env: {
      'TEST_ENCODER_EVIDENCE_DIR': evidence.path,
    },
  );
  final report = _output(result);
  for (final entry in {
    ..._mountedTests,
    'reference': ('reference_probe', _memoryTest),
  }.entries) {
    final receipt = File('${evidence.path}/${entry.key}');
    expect(
      receipt.existsSync(),
      isTrue,
      reason: 'No completed ${entry.value.$2}',
    );
    expect(receipt.readAsLinesSync(), contains('--ignored'), reason: entry.key);
    _passed(result, entry.value.$2);
  }
  _comparison(report);
  _compareObserved('${evidence.path}/observed.json');
  final measured = int.parse(
    File('${evidence.path}/peak-bytes').readAsStringSync(),
  );
  expect(
    _metrics(report),
    measured,
    reason: 'The script must report the actual native peak',
  );
}

/// Texts far beyond the limit: ordinary words in each language, and signs that
/// take many more tokens for their length.
const _longTexts = {
  'Dutch': 'Wij zoeken iemand die onze oude houten schuur kan repareren',
  'English': 'We are looking for someone who can repair our old wooden shed',
  'Russian': 'Мы ищем человека, который починит наш старый деревянный сарай',
  'digits and signs': '7 🚲 #4 § 91 ⚙️ 3/8 ± 0,25 ✂️ 6',
};

Future<void> _derivedQueriesFit() async {
  final requests = [
    for (final text in _longTexts.values)
      {
        'title': text,
        'description': List.filled(
          2048 ~/ (text.length + 1),
          text,
        ).join(' '),
      },
  ];
  final queries = await derivedQueries(requests);
  for (final (i, query) in queries.indexed) {
    final {'title': title, 'description': description} = requests[i];
    expect('$title $description', startsWith('$query '));
    expect(query, isNotEmpty);
  }
  final file = File('${_scratch().path}/queries.json')
    ..writeAsStringSync(jsonEncode(queries));
  _mounted(
    'derived_queries',
    'derived_queries_fit_the_token_limit_with_the_prompt_and_special_tokens',
    env: {'TEST_DERIVED_QUERIES': file.path},
  );
}

void main() {
  group('Locked library without a mounted model', () {
    for (final name in [
      'normalization_preserves_zero_and_scales_to_unit_length',
      'centering_subtracts_the_passage_background_mean',
      'zero_threads_returns_an_error_without_a_mounted_model',
    ]) {
      test(name.replaceAll('_', ' '), () => _passed(_unit, name));
    }
    test(
      'ships a locked library without weights, build products or deployment changes',
      _delivery,
    );
  });

  group('Mounted native encoder', () {
    for (final (target, name) in _mountedTests.values) {
      test(name.split('::').last.replaceAll('_', ' '), () {
        _mounted(target, name);
      });
    }
    test(
      'the search text of a long Request fits the token limit in every language',
      _derivedQueriesFit,
    );
    test(
      'compares observed queries, passages and means for all languages and checks the native peak',
      () {
        _metrics(_probeOutput());
      },
    );
    test(
      'reproduces reference batches offline with read-only model files and an empty home',
      _offline,
    );
    test(
      'loads x86-64 libraries with Bookworm symbol versions and the pinned runtime',
      _linkage,
    );
  });

  group('Native check exit status', () {
    test(
      'succeeds only after running the mounted tests and reporting their measurements',
      _scriptRunsMountedTests,
    );
    for (final state in ['unset', 'missing']) {
      test('reports unavailable when the model path is $state', () {
        final path = state == 'unset' ? null : '${_scratch().path}/absent';
        final result = _run(['bash', _script], bundle: path);
        final output = _output(result, exit: 3);
        expect(output.toLowerCase(), contains('unavailable'));
        expect(output, contains(_mount));
      });
    }
    test(
      'rejects a changed reference component even when the norm is unchanged',
      () {
        final document = contract('model/reference');
        final query = rows(document, 'queries').first;
        final vector = (query['vector']! as List<Object?>).cast<num>();
        vector[0] = -vector[0];
        final changed = File('${_scratch().path}/reference.json')
          ..writeAsStringSync(jsonEncode(document));
        final result = _run([
          'bwrap',
          '--die-with-parent',
          '--unshare-net',
          '--bind',
          '/',
          '/',
          '--dev',
          '/dev',
          '--proc',
          '/proc',
          '--ro-bind',
          _bundle,
          _bundle,
          '--ro-bind',
          changed.path,
          artifact(_reference).path,
          '--',
          'bash',
          _script,
        ], bundle: _bundle);
        final output = _output(result, exit: 1);
        expect(output, contains(query['id']));
      },
    );
  });
}
