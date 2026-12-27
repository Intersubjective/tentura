import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'statement_contract_fixture.dart';

const sentinel = '.tentura-provisioning-test';
const liveDirectory = '/opt/tentura';
const modelMount = '/models/encoder';
const commandDoubles = 'scripts/test_support/provisioning_commands_stub.py';
const committedManifest = '$contractDir/model/manifest.json';
const commit = '0123456789abcdef0123456789abcdef01234567';
const _sourceHost = 'https://models.fixture.invalid';
final serverImageDigest = 'sha256:${'a' * 64}';

String digestOf(List<int> bytes) => sha256.convert(bytes).toString();

Json _object(Object? value) => (value ?? const <String, Object?>{}) as Json;

/// PATH without the test-runner shims: no command here starts a test runner.
final String hostPath = Platform.environment['PATH']!
    .split(':')
    .where((entry) => !entry.endsWith('test_runner_shims'))
    .join(':');

String executable(String name) {
  for (final directory in hostPath.split(':')) {
    final file = File('$directory/$name');
    if (file.existsSync()) return file.path;
  }
  fail('$name is required on PATH for this suite');
}

final String _docker = executable('docker');

void writeExecutable(String path, String content) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  expect(Process.runSync('chmod', ['755', path]).exitCode, 0);
}

/// Every entry under [root], relative, with a content hash for files.
Map<String, String> treeOf(String root) => {
  for (final entity in Directory(
    root,
  ).listSync(recursive: true, followLinks: false))
    entity.path.substring(root.length + 1): entity is File
        ? digestOf(entity.readAsBytesSync())
        : '${FileSystemEntity.typeSync(entity.path, followLinks: false)}',
};

/// A small synthetic model with the layout of the real one.
class ModelBundle {
  ModelBundle(this.name, {Json Function(Json entry)? describe}) {
    final manifest =
        jsonDecode(artifact(committedManifest).readAsStringSync()) as Json;
    manifest['encoderVersion'] = 'synthetic-$name';
    manifest['files'] = [
      for (final MapEntry(key: path, value: bytes) in files.entries)
        (describe ?? (entry) => entry)({
          'path': path,
          'sha256': digestOf(bytes),
          'size': bytes.length,
        }),
    ];
    // A trailing newline: the digest is over the raw bytes, not the JSON.
    manifestBytes = utf8.encode(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    );
  }

  static const graph = 'onnx/model_quantized_acc4.onnx';
  static const weights = 'onnx/model_quantized.onnx_data';
  static const tokenizer = 'tokenizer.json';

  final String name;
  late final files = {
    graph: utf8.encode('graph of $name\n'),
    weights: utf8.encode('weights of $name\n' * 4000),
    tokenizer: utf8.encode('{"tokenizer": "$name"}\n'),
  };
  late final List<int> manifestBytes;

  String get digest => digestOf(manifestBytes);
  String get url => '$_sourceHost/bundles/$name';
}

class DeployResult {
  DeployResult(this.exitCode, this.output, this.errors);

  final int exitCode;
  final String output;
  final String errors;

  @override
  String toString() =>
      'exit $exitCode\n--- stdout\n$output\n--- stderr\n$errors';
}

/// A disposable VPS with a healthy release in the blue slot. deploy.sh runs
/// from its own directory there, as on the real host, with doubles for docker
/// and curl. Only `docker compose config` is the real command.
class ProvisioningHost {
  ProvisioningHost({String envFile = '', String override = 'services: {}\n'}) {
    addTearDown(() {
      Process.runSync('chmod', ['-R', 'u+rwX', root.path]);
      root.deleteSync(recursive: true);
    });
    _write(sentinel, '');
    for (final name in ['docker', 'curl']) {
      writeExecutable(
        '${root.path}/bin/$name',
        '#!/bin/bash\n'
            "exec python3 -B '${artifact(commandDoubles).path}' $name \"\$@\"\n",
      );
    }
    for (final file in [
      'deploy.sh',
      'compose.prod.yaml',
      'Caddyfile',
      'scripts/hasura_apply_metadata.sh',
    ]) {
      _write('vps/$file', artifact(file).readAsStringSync());
    }
    _write('vps/hasura/metadata.json', '{"metadata":{}}\n');
    _write('vps/compose.override.yaml', override);
    _write(
      'vps/.env',
      'SERVER_NAME=fixture.invalid\n'
          'HASURA_GRAPHQL_ADMIN_SECRET=fixture-only\n'
          'POSTGRES_PASSWORD=fixture-only\n'
          '$envFile',
    );
    _write('vps/.deploy-active', '$oldProject\n');
    _write('vps/.deploy-slots/$oldProject.yaml', 'services: {}\n');
    _write('vps/deploy.log', 'previous deployment record\n');
    for (final entry in ['index.html', 'flutter_bootstrap.js']) {
      _write('vps/web/$entry', 'previous build: $entry\n');
    }
    _write('vps/web/app-assets/8.0.0-old/main.dart.wasm', 'old\n');
    _write('vps/landing/index.html', 'landing\n');
    _write(
      'containers.json',
      jsonEncode({
        for (final service in ['proxy', 'hasura', 'tentura'])
          '$oldProject/$service': {
            'name': '$oldProject-$service',
            'image': 'previous-$service',
            'status': 'running',
            'config': <String, Object?>{},
          },
      }),
    );
    _write('trace.jsonl', '');
    Directory('${root.path}/tmp').createSync();
    const version = '9.0.0-new';
    _write('payload/app-assets/$version/main.dart.wasm', 'new\n');
    _write(
      'payload/index.html',
      '<script src="flutter_bootstrap.js?v=$version"></script>\n',
    );
    _write('payload/flutter_bootstrap.js', '"/app-assets/$version/"\n');
    final tar = Process.runSync('tar', [
      '-czf',
      '${root.path}/web.tar.gz',
      '-C',
      '${root.path}/payload',
      '.',
    ]);
    expect(tar.exitCode, 0, reason: '${tar.stderr}');
  }

  static const oldProject = 'tentura-blue';

  final Directory root = Directory(
    Directory.systemTemp
        .createTempSync('tentura-provisioning-')
        .resolveSymbolicLinksSync(),
  );
  late final String deployDir = '${root.path}/vps';
  late final String archiveDigest = digestOf(
    File('${root.path}/web.tar.gz').readAsBytesSync(),
  );

  void _write(String path, String content) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  File file(String path) => File('$deployDir/$path');

  Directory modelDirectory(ModelBundle bundle) =>
      Directory('$deployDir/models/${bundle.digest}');

  /// What the artifact source answers for this bundle.
  void serve(ModelBundle bundle) {
    for (final MapEntry(key: path, value: bytes) in bundle.files.entries) {
      servedFile(bundle, path)
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
  }

  File servedFile(ModelBundle bundle, String path) =>
      File('${root.path}/source/bundles/${bundle.name}/$path');

  void install(ModelBundle bundle, {String at = 'encoder-manifest.json'}) =>
      file(at)
        ..createSync(recursive: true)
        ..writeAsBytesSync(bundle.manifestBytes);

  /// Makes [bundle] the pinned one, served at its URL, and deploys it.
  Future<DeployResult> deployBundle(
    ModelBundle bundle, {
    Map<String, String> env = const {},
    String umask = '022',
  }) {
    serve(bundle);
    install(bundle);
    return deploy(
      env: {
        'SEMANTIC_SEARCH_ENABLED': 'true',
        'ENCODER_SOURCE_URL': bundle.url,
        ...env,
      },
      umask: umask,
    );
  }

  Future<DeployResult> deploy({
    Map<String, String> env = const {},
    String umask = '022',
    Future<void> Function(Process deploy)? whileRunning,
  }) async {
    // Refuse anything but the disposable directory made above.
    expect(File('${root.path}/$sentinel').existsSync(), isTrue);
    expect(root.path, isNot(startsWith(liveDirectory)));
    // deploy.sh removes an archive below /tmp after a success.
    final archive = File(
      '${root.path}/web.tar.gz',
    ).copySync('${root.path}/input.tar.gz');
    final process = await Process.start(
      'bash',
      [
        '-c',
        r'umask "$1"; shift; exec bash "$@" > ../stdout 2> ../stderr',
        'deploy',
        umask,
        '$deployDir/deploy.sh',
        archive.path,
        commit,
      ],
      workingDirectory: deployDir,
      includeParentEnvironment: false,
      environment: {
        'PATH': '${root.path}/bin:$hostPath',
        'HOME': Platform.environment['HOME'] ?? root.path,
        'TMPDIR': '${root.path}/tmp',
        'LC_ALL': 'C',
        'DEPLOY_DIR': deployDir,
        'LANDING_ARCHIVE': '${root.path}/no-landing.tar.gz',
        'PROVISIONING_ROOT': root.path,
        'PROVISIONING_REAL_DOCKER': _docker,
        ...env,
      },
    );
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    await whileRunning?.call(process);
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        fail('deploy.sh did not finish: ${_result(-1)}');
      },
    );
    return _result(exitCode);
  }

  DeployResult _result(int exitCode) => DeployResult(
    exitCode,
    File('${root.path}/stdout').readAsStringSync(),
    File('${root.path}/stderr').readAsStringSync(),
  );

  List<Json> get trace => [
    for (final line in File('${root.path}/trace.jsonl').readAsLinesSync())
      jsonDecode(line) as Json,
  ];

  void clearTrace() => File('${root.path}/trace.jsonl').writeAsStringSync('');

  /// Every attempted download: failed and refused ones are traced as well.
  List<String> get fetched => [
    for (final event in trace)
      if (const {'fetch', 'refused'}.contains(event['event']))
        event['url']! as String,
  ];

  /// The configurations with which deploy.sh started a Tentura server.
  List<Json> get startedServers => [
    for (final event in trace)
      if (event['event'] == 'up' && event['service'] == 'tentura')
        event['config']! as Json,
  ];

  /// Containers that were stopped or removed, in order.
  List<String> get retired => [
    for (final event in trace)
      if (const {'stop', 'rm', 'down'}.contains(event['event']))
        ...(event['containers']! as List<Object?>).cast<String>(),
  ];

  Json get _containers =>
      jsonDecode(File('${root.path}/containers.json').readAsStringSync())
          as Json;

  /// Running Tentura servers by project.
  Map<String, Json> get runningServers => {
    for (final MapEntry(:key, :value) in _containers.entries)
      if (key.endsWith('/tentura') && _object(value)['status'] == 'running')
        key.split('/').first: _object(value),
  };

  /// The bundle directory mounted by the only running server.
  String? get mountedModel =>
      modelMounts(
            _object(runningServers.values.single['config']),
          ).singleOrNull?['source']
          as String?;

  String get activeProject => file('.deploy-active').readAsStringSync().trim();

  /// The active release as Compose reads it from the files alone, later and
  /// without the environment of the deploy.
  Json activeConfig() => composeConfig(
    [
      'compose.prod.yaml',
      'compose.override.yaml',
      '.deploy-slots/$activeProject.yaml',
    ],
    project: activeProject,
    directory: deployDir,
    env: {
      'DEPLOY_WEB_ROOT': '$deployDir/web',
      'DEPLOY_LANDING_ROOT': '$deployDir/landing',
    },
  );
}

List<Json> mountsOf(Json service) =>
    ((service['volumes'] ?? const <Object?>[]) as List<Object?>).cast<Json>();

/// Mounts that expose a model: by target, or by a source below `models/`.
List<Json> modelMounts(Json service) => [
  for (final mount in mountsOf(service))
    if ('${mount['target']}/'.startsWith('/models/') ||
        '${mount['source']}/'.contains('/models/'))
      mount,
];

Json environmentOf(Json service) => _object(service['environment']);

Json composeConfig(
  List<String> files, {
  required String project,
  required String directory,
  Map<String, String> env = const {},
}) {
  final result = Process.runSync(
    _docker,
    [
      'compose',
      '-p',
      project,
      for (final file in files) ...['-f', file],
      'config',
      '--format',
      'json',
    ],
    workingDirectory: directory,
    includeParentEnvironment: false,
    environment: {
      'PATH': hostPath,
      'HOME': Platform.environment['HOME'] ?? directory,
      'DOCKER_HOST': 'unix:///nonexistent/provisioning-test.sock',
      ...env,
    },
  );
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode('${result.stdout}') as Json;
}

/// The directory holds every file of the manifest, byte for byte.
void expectVerified(ProvisioningHost host, ModelBundle bundle) {
  final directory = host.modelDirectory(bundle);
  final manifest = jsonDecode(utf8.decode(bundle.manifestBytes)) as Json;
  for (final entry in rows(manifest, 'files')) {
    final file = File('${directory.path}/${entry['path']}');
    expect(file.existsSync(), isTrue, reason: 'missing ${file.path}');
    final bytes = file.readAsBytesSync();
    expect(bytes.length, entry['size'], reason: file.path);
    expect(digestOf(bytes), entry['sha256'], reason: file.path);
  }
}
