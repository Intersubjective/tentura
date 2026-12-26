// The pg shards of the Pipeline run the Hasura half of the server tests: their
// test container can use Docker, the Hasura image is already there when the
// tests start, and it is the same version everywhere.

// Every shard is simulated in one `setUpAll`, and the session image needs a
// child `dart` process: more than the default limit allows on a slow runner.
@Tags(['repo-files'])
@Timeout(Duration(minutes: 3))
library;

// Match the other CI workflow tests' use of the transitively supplied parser.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../support/ci_shard_simulation.dart';

/// Image references of the Hasura engine that [calls] pull.
List<String> _hasuraPulls(List<ToolCall> calls) => [
  for (final call in calls)
    // Global options may precede `pull`.
    if (call.args.indexOf('pull') case final at
        when at >= 0 && !call.args.take(at).contains('run'))
      ...call.args.skip(at + 1).where((a) => a.contains('graphql-engine')),
];

List<String> _pullsBeforeTests(ShardRun run) => [
  for (final step in run.steps)
    if (step.index < run.testStepIndex) ..._hasuraPulls(step.docker),
];

/// The image `IsolatedHasuraSession.start` asks Docker to run.
Future<String> _sessionImage() async {
  final temp = Directory.systemTemp.createTempSync('tentura_fake_docker_');
  try {
    final log = File('${temp.path}/calls');
    final docker = File('${temp.path}/docker')
      ..writeAsStringSync('''
#!/bin/sh
printf '%s\\n' "\$@" ---- >> '${log.path}'
# Refuse to start a container, so that nothing waits for its health.
[ "\$1" != run ]
''');
    Process.runSync('chmod', ['+x', docker.path]);
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['test/support/docker_availability_probe.dart', 'start'],
      environment: {
        'PATH': '${temp.path}:/usr/bin:/bin',
        'TENTURA_PG_TESTS_REQUIRED': '0',
      },
    );
    // Only what is started counts: the session may also inspect or pull it.
    final images = [
      for (final call in (log.existsSync() ? log.readAsStringSync() : '').split(
        '----\n',
      ))
        if (call.startsWith('run\n') || call.startsWith('container\nrun\n'))
          ...call
              .split('\n')
              .where((l) => RegExp(r'^\S*graphql-engine\S*$').hasMatch(l)),
    ];
    expect(
      images,
      hasLength(1),
      reason: 'no Hasura image started: ${result.stdout}${result.stderr}',
    );
    return images.single;
  } finally {
    temp.deleteSync(recursive: true);
  }
}

String _composeImage(String file) {
  final compose =
      loadYaml(File('${repoRoot.path}/$file').readAsStringSync()) as YamlMap;
  final image =
      ((compose['services'] as YamlMap)['hasura'] as YamlMap)['image']
          as String;
  // `${VAR:-default}` starts the default unless overridden.
  return image.replaceAllMapped(RegExp(r'\$\{\w+:?-([^}]*)\}'), (m) => m[1]!);
}

String _withoutRegistry(String image) =>
    image.replaceFirst(RegExp(r'^docker\.io/'), '');

/// Value of `--[option] value` / `--[option]=value` in [args].
List<String> _optionValues(List<String> args, String option) {
  final at = args.indexOf('--$option');
  final inline = args.where((a) => a.startsWith('--$option='));
  final value = at >= 0 && at + 1 < args.length
      ? args[at + 1]
      : inline.isEmpty
      ? ''
      : inline.first.substring(option.length + 3);
  return value.split(',').map((v) => v.trim()).toList();
}

void main() {
  final runs = <String, ShardRun>{};

  setUpAll(() async {
    for (final target in [...nonPgTargets, ...pgTargets]) {
      runs[target] = await runShard(target);
    }
  });

  bool hasDockerAccess(ShardRun run) =>
      run.mountsDockerSocket && run.hasDockerClient;

  group('Docker in the Pipeline test shards', () {
    test('the test container of every pg shard can use Docker (socket and '
        'client) or is given a Hasura service address', () {
      for (final target in pgTargets) {
        final run = runs[target]!;
        expect(
          hasDockerAccess(run) || run.hasHasuraServiceAddress,
          isTrue,
          reason:
              '$target: socket mounted: ${run.mountsDockerSocket}, docker '
              'client: ${run.hasDockerClient}\n${run.testContainerArgs}',
        );
      }
    });

    test('the pg shards get Docker and no other container or job does', () {
      for (final target in pgTargets) {
        final run = runs[target]!;
        expect(
          hasDockerAccess(run) || run.hasHasuraServiceAddress,
          isTrue,
          reason: '$target has no Docker to begin with',
        );
      }
      for (final target in nonPgTargets) {
        final run = runs[target]!;
        expect(run.mountsDockerSocket, isFalse, reason: target);
        expect(run.hasHasuraServiceAddress, isFalse, reason: target);
        for (final env in run.environments) {
          expect(env.keys, isNot(contains('DOCKER_HOST')), reason: target);
        }
      }
      // The codegen container of a pg shard is not the test container.
      for (final run in runs.values) {
        for (final step in run.steps) {
          if (step.index == run.testStepIndex) continue;
          for (final call in step.docker) {
            expect(
              call.args.where((a) => a.contains('docker.sock')),
              isEmpty,
              reason: '${run.target}: ${step.name}',
            );
          }
        }
      }
      final jobs = loadPipeline()['jobs'] as YamlMap;
      for (final job in jobs.entries) {
        if (job.key == 'test-shards') continue;
        expect(
          '${job.value}',
          isNot(contains('docker.sock')),
          reason: '${job.key}',
        );
      }
    });

    test('the pg shards that have Docker still leave the toolchain and mr '
        'suites out of the pooled and multi-connection runs', () {
      var multiConnectionRuns = 0;
      for (final target in pgTargets) {
        final run = runs[target]!;
        expect(
          hasDockerAccess(run) || run.hasHasuraServiceAddress,
          isTrue,
          reason: target,
        );
        final selected = [
          for (final call in run.dartTests)
            if (call.environment['TENTURA_TEST_PG_POOL_SIZE'] == '1' ||
                _optionValues(call.args, 'tags').contains('multi-connection'))
              call,
        ];
        expect(selected, isNotEmpty, reason: target);
        for (final call in selected) {
          if (_optionValues(call.args, 'tags').contains('multi-connection')) {
            multiConnectionRuns++;
          }
          expect(
            _optionValues(call.args, 'exclude-tags'),
            containsAll(['mr', 'toolchain']),
            reason: '$target: ${call.args}',
          );
        }
      }
      expect(multiConnectionRuns, isPositive);
    });
  });

  group('Hasura image', () {
    test('every pg shard pulls it before the tests start, and no other shard '
        'pulls it', () {
      for (final target in pgTargets) {
        expect(_pullsBeforeTests(runs[target]!), isNotEmpty, reason: target);
      }
      for (final target in nonPgTargets) {
        expect(
          [for (final s in runs[target]!.steps) ..._hasuraPulls(s.docker)],
          isEmpty,
          reason: target,
        );
      }
    });

    test('a failed pull fails the pg shard', () async {
      final run = await runShard(
        pgTargets.first,
        failingPull: 'graphql-engine',
      );
      final pulling = [
        for (final step in run.steps)
          if (_hasuraPulls(step.docker).isNotEmpty) step,
      ];
      expect(pulling, isNotEmpty, reason: 'no step pulls the Hasura image');
      for (final step in pulling) {
        expect(step.exitCode, isNot(0), reason: '${step.name}: ${step.output}');
        expect(step.continueOnError, isFalse, reason: step.name);
      }
    });

    test('the isolated test session, the pull step and both compose files name '
        'the same explicit version', () async {
      final pulled = {
        for (final target in pgTargets) ..._pullsBeforeTests(runs[target]!),
      };
      final references = {
        'isolated_hasura_session.dart': await _sessionImage(),
        'compose.dev.yaml': _composeImage('compose.dev.yaml'),
        'compose.prod.yaml': _composeImage('compose.prod.yaml'),
        for (final image in pulled) 'pipeline.yml pull of $image': image,
      };
      final explicit = RegExp(
        r'^hasura/graphql-engine:v\d+\.\d+\.\d+[\w.@:-]*$',
      );
      for (final reference in references.entries) {
        expect(
          _withoutRegistry(reference.value),
          matches(explicit),
          reason: '${reference.key} must name a version, not latest',
        );
      }
      expect(pulled, isNotEmpty, reason: 'pipeline.yml pulls no Hasura image');
      expect(
        references.values.map(_withoutRegistry).toSet(),
        hasLength(1),
        reason: '$references',
      );
    });
  });
}
