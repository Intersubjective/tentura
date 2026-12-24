@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../agent/mcp/mcp_coverage_fixture.dart' show shallowCiHistorySkip;
import 'statement_contract_fixture.dart';

const _tools = 'scripts/statement_search';
const _cli = '$_tools/model_manifest.sh';
const _suite = 'packages/server/test/statement_search';
final _criteria = _read(artifact('$_suite/model_fixture_criteria.json'));
final _manifest = _text(_criteria, 'manifest');
final _reference = _text(_criteria, 'reference');
final _model = _manifest.substring(0, _manifest.lastIndexOf('/'));
const _staging = 'packages/server/models/encoder';
const _graph = 'onnx/model_quantized_acc4.onnx';
const _weights = 'onnx/model_quantized.onnx_data';
const _tokenizer = 'tokenizer.json';
const _languages = {'NL', 'EN', 'RU'};

// Independently measured from gemma-mini20-hub, not from the release manifest.
const _assets = {
  _graph: (
    499304,
    '312a40106c1274e0719c350f00a6b8ab10b5b5f5b8572124ee936ac7e2079393',
  ),
  _weights: (
    224556704,
    '40f2e0d8570038a731e81e4201b88e4f13e7fcce876cf1dfbe6e56c2bd101183',
  ),
  _tokenizer: (
    7196791,
    '35658dead2e1f34cc93a1d6e498e416da2e445743d2836d215d1905eb3743ea1',
  ),
};

// ModelSpec defaults to 256, not the standalone model card's 512.
const _settings = {
  'sourceCommit': '84263d2',
  'runtimeName': 'onnxruntime',
  'runtimeVersion': '1.32.0',
  'pooling': 'sentence_embedding',
  'normalization': 'l2',
  'truncation': 256,
  'dimension': 768,
  'queryPrompt': 'task: search result | query: ',
  'passagePrompt': 'title: none | text: ',
};

String _digest(File file) => sha256.convert(file.readAsBytesSync()).toString();
Json _read(File file) => jsonDecode(file.readAsStringSync()) as Json;
Json get _release => _read(artifact(_manifest));
Json get _vectors => _read(artifact(_reference));
String _text(Json row, String key) {
  final value = row[key];
  expect(value, isA<String>(), reason: key);
  final text = value! as String;
  expect(text.trim(), isNotEmpty, reason: key);
  return text;
}

File _pinned(Json entry) {
  final file = artifact(_text(entry, 'path'));
  expect(file.lengthSync(), isPositive);
  expect(entry['sha256'], _digest(file), reason: file.path);
  return file;
}

List<Json> _multilingual(Json document, String key) {
  final entries = rows(document, key);
  expect(
    entries.map((r) => r['language']),
    containsAll(_languages),
    reason: key,
  );
  for (final entry in entries) {
    _text(entry, 'text');
  }
  return entries;
}

// A fresh checkout of only the release artifacts and CLI, with no sibling,
// workspace .venv, ambient encoder path or network-based package resolution.
Directory _checkout() {
  final temp = Directory.systemTemp.createTempSync('offline-encoder-');
  addTearDown(() => temp.deleteSync(recursive: true));
  final root = temp.createTempSync('tentura-');
  for (final dir in [_tools, _model]) {
    final source = Directory('${repo.path}/$dir');
    if (!source.existsSync()) continue;
    for (final file
        in source
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      if (file.path.contains('/__pycache__/')) continue;
      final target = File(
        '${root.path}${file.path.substring(repo.path.length)}',
      );
      target.parent.createSync(recursive: true);
      file.copySync(target.path);
    }
  }
  return root;
}

String _run(
  Directory root,
  List<String> args,
  int expected, {
  String? encoder,
  String? runtime,
  List<String> command = const ['bash', _cli],
}) {
  final result = Process.runSync(
    command.first,
    [...command.skip(1), ...args],
    workingDirectory: root.path,
    includeParentEnvironment: false,
    environment: {
      'PATH': Platform.environment['PATH']!,
      'HOME': root.parent.path,
      'PYTHONNOUSERSITE': '1',
      'PYTHONDONTWRITEBYTECODE': '1',
      'HF_HUB_OFFLINE': '1',
      'TENTURA_ENCODER_DIR': ?encoder,
      'PYTHONPATH': ?runtime,
    },
  );
  final output = '${result.stdout}\n${result.stderr}';
  expect(result.exitCode, expected, reason: '$command $args: $output');
  return output;
}

// Exercise the shipped comparison mode specified by cliContract, never a
// caller-supplied executable or a test double for the comparator.
String _compare(
  Directory root,
  File observed, {
  required int expected,
  required num difference,
}) {
  final output = _run(root, ['--compare', observed.path], expected);
  if (expected == 0) {
    expect(output.trim(), isNotEmpty, reason: 'Missing comparison report');
    final report = File('${root.path}/report.txt')..writeAsStringSync(output);
    // Use the same report assertions as the opt-in real encoder run. This
    // branch of the test helper reads only the supplied reference and report.
    _run(
      root,
      [
        '--assert-report',
        '${root.path}/$_reference',
        report.path,
        '$difference',
      ],
      0,
      command: [
        'python3',
        artifact('$_suite/check_reference_reproduction.py').path,
      ],
    );
  }
  return output;
}

// The tiny bundle has its own manifest. No release bytes, fixtures or
// installed inference library are needed to exercise --verify.
class _Bundle {
  _Bundle() {
    Json evidencePin(String path, String content) {
      final file = File('${root.path}/$path')..writeAsStringSync(content);
      return {'path': path, 'sha256': _digest(file)};
    }

    manifest['license'] = {
      'id': 'Apache-2.0',
      'source': 'https://example.org/embeddinggemma-2',
      'files': [
        evidencePin('LICENSE.txt', 'Synthetic license text'),
        evidencePin('NOTICE.txt', 'Synthetic attribution'),
      ],
    };
    manifest['background'] = evidencePin(
      'background.json',
      jsonEncode({
        'entries': [
          for (final lang in _languages)
            {'language': lang, 'text': 'Sample $lang'},
        ],
      }),
    );
    for (final entry in rows(manifest, 'files')) {
      final path = _text(entry, 'path');
      final file = asset(path)
        ..createSync(recursive: true)
        ..writeAsStringSync('synthetic payload for $path');
      entry['size'] = file.lengthSync();
      entry['sha256'] = _digest(file);
    }
    writeManifest();
    writeVersions();
    installRuntime(_text(manifest, 'runtimeVersion'));
    verify(); // Every mutation starts with a known-good invocation.
  }

  final root = _checkout();
  final Json manifest = {
    'version': 1,
    ..._settings,
    'encoderVersion': 'tiny-encoder-2',
    'backgroundVersion': 'sample-requests-3',
    'distributionApproved': false,
    'files': [
      for (final path in _assets.keys) <String, Object?>{'path': path},
    ],
  };
  late final bundle = '${root.parent.path}/tiny bundle';
  late final pin = File('${root.path}/synthetic.json');
  late String runtime;

  File asset(String path) => File('$bundle/$path');
  File evidence(Json entry) => File('${root.path}/${_text(entry, 'path')}');
  void writeManifest() => pin.writeAsStringSync(jsonEncode(manifest));
  void writeVersions([String? mismatch]) {
    asset('bundle.json').writeAsStringSync(
      jsonEncode({
        for (final key in ['encoderVersion', 'backgroundVersion'])
          key: key == mismatch ? 'other-$key' : manifest[key],
      }),
    );
  }

  // Model-free Python distribution double. Change the installed version, not
  // the manifest or bundle declaration, to catch checks against the wrong pin.
  void installRuntime(String version) {
    runtime = '${root.parent.path}/runtime-$version';
    File('$runtime/onnxruntime-$version.dist-info/METADATA')
      ..createSync(recursive: true)
      ..writeAsStringSync('Name: onnxruntime\nVersion: $version\n');
    File(
      '$runtime/onnxruntime.py',
    ).writeAsStringSync('__version__ = "$version"\n');
  }

  String verify({String? violation, bool viaEnv = false}) {
    final output = _run(
      root,
      [
        '--verify',
        '--manifest',
        pin.path,
        if (!viaEnv) ...['--bundle', bundle],
      ],
      violation == null ? 0 : 1,
      encoder: viaEnv ? bundle : null,
      runtime: runtime,
    );
    expect(output, contains(violation ?? _digest(pin)));
    return output;
  }
}

String _git(List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: repo.path);
  expect(result.exitCode, 0, reason: '$args: ${result.stderr}');
  return result.stdout.toString().trimRight();
}

// Audit only the landing that adds this tool, not subsequent delivery work.
// Before landing, include new files not yet in the index as well as the diff.
String _landingChanges() {
  final landing = _git([
    'log',
    '-1',
    '--diff-filter=A',
    '--format=%H',
    '--',
    _cli,
  ]);
  const paths = [
    'scripts',
    '.github/workflows',
    'packages/server/lib',
    'packages/server/bin',
  ];
  final diff = _git([
    'diff',
    '--no-renames',
    '--unified=0',
    if (landing.isEmpty) 'HEAD' else ...['$landing^', landing],
    '--',
    ...paths,
  ]);
  final additions = StringBuffer();
  for (final line in const LineSplitter().convert(diff)) {
    if (line.startsWith('+++ b/')) {
      additions.writeln('FILE ${line.substring(6)}');
    } else if (line.startsWith('+')) {
      additions.writeln(line.substring(1));
    }
  }
  if (landing.isEmpty) {
    final other = _git([
      'ls-files',
      '--others',
      '--exclude-standard',
      '--',
      ...paths,
    ]);
    for (final path in const LineSplitter().convert(other)) {
      additions
        ..writeln('FILE $path')
        ..writeln(artifact(path).readAsStringSync());
    }
  }
  return additions.toString();
}

void main() {
  group('Published encoder contract', () {
    test(
      'pins the exact graph, external weights and tokenizer under safe bundle paths',
      () {
        final release = _release;
        expect(release['version'], greaterThan(0));
        expect(release['distributionApproved'], isFalse);
        final paths = <String>{};
        for (final entry in rows(release, 'files')) {
          final path = _text(entry, 'path');
          expect(path, isNot(matches(r'^/|^[A-Za-z]:|\\')));
          expect(path.split('/'), isNot(contains('..')));
          expect(paths.add(path), isTrue, reason: 'duplicate $path');
          expect(entry['size'], allOf(isA<int>(), isPositive));
          expect(entry['sha256'], matches(r'^[0-9a-f]{64}$'));
          if (_assets[path] case final expected?) {
            expect((entry['size'], entry['sha256']), expected, reason: path);
          }
        }
        expect(paths, containsAll(_assets.keys));
      },
    );

    test(
      'matches the reference encoder settings including literal prompt spaces',
      () {
        final release = _release;
        for (final setting in _settings.entries) {
          expect(release[setting.key], setting.value, reason: setting.key);
        }
        _text(release, 'encoderVersion');
        _text(release, 'backgroundVersion');
      },
    );

    test('identifies the model license, source and verified notice bytes', () {
      final license = _release['license']! as Json;
      expect(license['id'], 'Apache-2.0');
      expect(_text(license, 'source'), contains('embeddinggemma-2'));
      final notices = rows(license, 'files');
      expect(notices, isNotEmpty);
      notices.forEach(_pinned);
      expect(
        notices.map((row) => row['sha256']),
        contains(
          'cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30',
        ),
        reason: 'include the original Apache license from gemma-mini20-hub',
      );
    });

    test('pins disjoint Dutch, English and Russian background requests', () {
      final background = _read(_pinned(_release['background']! as Json));
      String fold(Json entry) => _text(
        entry,
        'text',
      ).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      final examples = _vectors;
      final reference = {
        'queries',
        'passages',
      }.expand((k) => _multilingual(examples, k)).map(fold).toSet();
      for (final entry in _multilingual(background, 'entries')) {
        expect(reference, isNot(contains(fold(entry))));
      }
    });

    test(
      'ships finite unit vectors and passage means at the recorded CPU tolerance',
      () {
        final reference = _vectors;
        final tolerance = reference['cpuTolerance']! as num;
        expect(tolerance, inExclusiveRange(0, 1));
        final dimension = _release['dimension'];
        final ids = <String>{};
        for (final kind in ['queries', 'passages']) {
          for (final entry in _multilingual(reference, kind)) {
            final id = _text(entry, 'id');
            expect(ids.add(id), isTrue, reason: id);
            final vector = (entry['vector']! as List<Object?>).cast<num>();
            expect(vector.length, dimension, reason: id);
            final norm = math.sqrt(
              vector.fold<double>(0, (sum, v) => sum + v * v),
            );
            expect(norm, closeTo(1, tolerance), reason: id);
            if (kind == 'passages') {
              expect(entry['mean'], inInclusiveRange(-1, 1), reason: id);
            }
          }
        }
      },
    );
  });

  group('Offline manifest verification', () {
    test(
      'prints the manifest digest for a supplied directory or environment mount',
      () {
        _Bundle().verify(viaEnv: true);
      },
    );

    for (final source in ['unset', '--bundle', 'TENTURA_ENCODER_DIR']) {
      test(
        'reports an unavailable bundle for $source without claiming a verification failure',
        () {
          final root = _checkout();
          final path = '${root.path}/does-not-exist';
          for (final verify in [true, false]) {
            final output = _run(
              root,
              [
                if (verify) '--verify',
                if (source == '--bundle') ...['--bundle', path],
              ],
              3,
              encoder: source == 'TENTURA_ENCODER_DIR' ? path : null,
            );
            expect(output.toLowerCase(), contains('unavailable'));
            expect(
              output,
              contains(source == 'unset' ? 'TENTURA_ENCODER_DIR' : path),
            );
          }
        },
      );
    }

    test('requires a separate reference checkout only for reproduction', () {
      final b = _Bundle();
      final output = _run(
        b.root,
        ['--manifest', b.pin.path, '--bundle', b.bundle],
        3,
        runtime: b.runtime,
      );
      expect(
        output.toLowerCase(),
        allOf(contains('unavailable'), contains('searchexp')),
      );
    });

    for (final key in [
      ..._settings.keys,
      'encoderVersion',
      'backgroundVersion',
    ]) {
      test('names an omitted or empty $key', () {
        final b = _Bundle();
        b.manifest.remove(key);
        b
          ..writeManifest()
          ..verify(violation: key);
        b.manifest[key] = '';
        b
          ..writeManifest()
          ..verify(violation: key);
      });
    }

    for (final path in _assets.keys) {
      test('rejects a same-size byte change and truncation of $path', () {
        final b = _Bundle();
        final file = b.asset(path);
        final original = file.readAsBytesSync();
        file.writeAsBytesSync([...original]..[0] ^= 1);
        b.verify(violation: path);
        file.writeAsBytesSync(original.sublist(0, original.length - 1));
        b.verify(violation: path);
      });
    }
    for (final path in [_weights, _tokenizer]) {
      test('names missing $path without fetching it', () {
        final b = _Bundle();
        final file = b.asset(path)..deleteSync();
        b.verify(violation: path);
        expect(file.existsSync(), isFalse);
      });
    }
    for (final key in [
      'encoderVersion',
      'backgroundVersion',
      'runtimeVersion',
    ]) {
      test('reports expected and actual $key independently', () {
        final b = _Bundle();
        final actual = key == 'runtimeVersion' ? '1.31.9' : 'other-$key';
        if (key == 'runtimeVersion') {
          b.installRuntime(actual);
        } else {
          b.writeVersions(key);
        }
        final output = b.verify(violation: actual);
        expect(output, contains(_text(b.manifest, key)));
      });
    }
    for (final key in ['id', 'source']) {
      test('names an omitted or empty license $key', () {
        final b = _Bundle();
        final license = (b.manifest['license']! as Json)..remove(key);
        b
          ..writeManifest()
          ..verify(violation: 'license.$key');
        license[key] = '';
        b
          ..writeManifest()
          ..verify(violation: 'license.$key');
      });
    }
    test('names each altered or missing license text', () {
      final b = _Bundle();
      for (final entry in rows(b.manifest['license']! as Json, 'files')) {
        final file = b.evidence(entry);
        final bytes = file.readAsBytesSync();
        file.writeAsStringSync('changed notice');
        b.verify(violation: _text(entry, 'path'));
        file.deleteSync();
        b.verify(violation: _text(entry, 'path'));
        file.writeAsBytesSync(bytes);
      }
    });
    test('rejects changes to an individual background request', () {
      final b = _Bundle();
      final entry = b.manifest['background']! as Json;
      final file = b.evidence(entry);
      final background = _read(file);
      rows(background, 'entries').first['text'] = 'Another synthetic request';
      file.writeAsStringSync(jsonEncode(background));
      b.verify(violation: _text(entry, 'path'));
    });
  });

  group('Model-free fixture comparison', () {
    test(
      'validates at most one MiB of local fixtures without a sibling or encoder mount',
      () {
        final root = _checkout();
        final reference = artifact(_reference);
        final files = Directory(
          '${root.path}/$_model',
        ).listSync(recursive: true).whereType<File>();
        expect(
          files.fold<int>(0, (n, f) => n + f.lengthSync()),
          lessThanOrEqualTo(1024 * 1024),
        );
        final copy = reference.copySync('${root.path}/actual.json');
        _compare(root, copy, expected: 0, difference: 0);
      },
    );
    for (final (kind, field) in [
      ('queries', 'vector'),
      ('passages', 'vector'),
      ('passages', 'mean'),
    ]) {
      test(
        'accepts $kind $field noise within tolerance and identifies larger drift',
        () {
          final root = _checkout();
          final file = File('${root.path}/observed.json');
          for (final scale in [0.5, 2.0]) {
            final data = _vectors;
            final entry = rows(data, kind).last;
            final delta = scale * (data['cpuTolerance']! as num);
            if (field == 'mean') {
              entry['mean'] = (entry['mean']! as num) + delta;
            } else {
              (entry['vector']! as List<Object?>).cast<num>().last += delta;
            }
            file.writeAsStringSync(jsonEncode(data));
            final output = _compare(
              root,
              file,
              expected: scale < 1 ? 0 : 1,
              difference: delta,
            );
            if (scale > 1) expect(output, contains(_text(entry, 'id')));
          }
        },
      );
    }
  });

  group('Local model isolation', () {
    test(
      'the offline verifier ships without publication steps or server startup changes',
      () {
        if (shallowCiHistorySkip != null) {
          stderr.writeln(
            'UNAVAILABLE: verifier landing history: $shallowCiHistorySkip',
          );
          artifact(_cli);
          return;
        }
        final changes = _landingChanges();
        expect(
          changes,
          contains('FILE $_cli'),
          reason: 'No offline verifier delivered',
        );
        // This tooling-only landing has no server implementation changes.
        expect(
          changes,
          isNot(
            matches(
              RegExp('^FILE packages/server/(lib|bin)/', multiLine: true),
            ),
          ),
        );
        final publication = RegExp(
          r'\b(?:publish|upload|push|release|deploy)(?:ing)?\b|\b(?:scp|rsync|twine)\b|'
          r'\bcurl\b.*(?:-T\b|--upload-file|--data|-X\s*(?:POST|PUT))|'
          r'\b(?:aws\s+s3|gsutil|rclone)\s+(?:cp|copy|sync)\b',
          caseSensitive: false,
        );
        final executable = const LineSplitter()
            .convert(changes)
            .map((line) => line.trim())
            .where(
              (line) => !line.startsWith('#') && !line.startsWith('FILE '),
            );
        expect(
          executable.where(publication.hasMatch),
          isEmpty,
          reason: 'review new publication steps',
        );
      },
    );
    test(
      'keeps graph, weights and tokenizer untracked and ignores the staging directory',
      () {
        final tracked = Process.runSync('git', [
          'ls-files',
          '-z',
        ], workingDirectory: repo.path);
        expect(tracked.exitCode, 0, reason: '${tracked.stderr}');
        final assets = RegExp(
          r'(\.onnx(_data)?|\.safetensors|/tokenizer\.json|^tokenizer\.json)$',
        );
        expect(
          tracked.stdout.toString().split('\x00').where(assets.hasMatch),
          isEmpty,
        );
        for (final path in _assets.keys) {
          final ignored = Process.runSync('git', [
            'check-ignore',
            '$_staging/$path',
          ], workingDirectory: repo.path);
          expect(
            ignored.exitCode,
            0,
            reason: 'git must ignore $_staging/$path',
          );
        }
      },
    );
    for (final prefix in ['', 'packages/server/']) {
      test('$prefix.dockerignore excludes the local encoder tree', () {
        final staging = _staging.substring(prefix.length);
        final rules = artifact('$prefix.dockerignore').readAsLinesSync();
        // Accepted explicit tree guards: the staging directory, its models
        // parent, or **/models, optionally with a leading/trailing slash or
        // recursive /**. Require the guard after the last inclusion so no
        // later exception can reopen it. Do not emulate Docker's glob engine.
        final accepted = {
          for (final dir in [
            staging,
            staging.substring(0, staging.lastIndexOf('/')),
            '**/models',
          ])
            for (final start in ['', '/'])
              for (final end in ['', '/', '/**']) '$start$dir$end',
        };
        final lastInclude = rules.lastIndexWhere(
          (line) => line.trim().startsWith('!'),
        );
        expect(
          rules.skip(lastInclude + 1).map((rule) => rule.trim()),
          anyElement(isIn(accepted)),
          reason: 'exclude $staging after the final inclusion',
        );
      });
    }
  });
}
