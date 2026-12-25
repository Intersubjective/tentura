// Runs one shard of the `test-shards` job of .github/workflows/pipeline.yml the
// way the runner would, with `docker` replaced by a recorder, and then the
// script of the test container with its tools replaced by recorders. Tests see
// what each shard really gets (mounts, environment, commands), however the
// workflow spells it.

// Match the other CI workflow tests' use of the transitively supplied parser.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

final repoRoot = Directory.current.parent.parent;

// Stand-ins for the matrix that the `changes` job computes when it runs: two
// shards of each kind (the first and a last one) take every path of the job,
// however many shards there are.
const nonPgTargets = [
  'lints',
  'server',
  'client-analyze',
  'client-1',
  'client-2',
];
const pgTargets = ['pg-1', 'pg-2'];

const testStepName = r'Run ${{ matrix.target }} checks in builder container';

const _matrix = {
  'lints': {'package': '', 'shard': ''},
  'server': {'package': 'server', 'shard': ''},
  'client-analyze': {'package': 'client', 'shard': ''},
  'client-1': {'package': 'client', 'shard': '1/2'},
  'client-2': {'package': 'client', 'shard': '2/2'},
  'pg-1': {'package': 'server', 'shard': '1/2'},
  'pg-2': {'package': 'server', 'shard': '2/2'},
};

/// One invocation of a recorded tool.
typedef ToolCall = ({
  String tool,
  List<String> args,
  Map<String, String> environment,
});

/// A `run` step of the job as executed for one matrix target.
typedef ExecutedStep = ({
  int index,
  String name,
  int exitCode,
  bool continueOnError,
  String output,
  List<ToolCall> docker,
});

final class ShardRun {
  ShardRun._(this.target, this.steps, this.testStepIndex, this.container);

  final String target;
  final List<ExecutedStep> steps;
  final int testStepIndex;

  /// Tools called by the script of the test container.
  final List<ToolCall> container;

  ExecutedStep get testStep =>
      steps.singleWhere((s) => s.index == testStepIndex);

  /// The `docker run` that starts the test container.
  List<String> get testContainerArgs => testStep.docker
      .lastWhere((c) => c.args.firstOrNull == 'run' && c.args.contains('-c'))
      .args;

  /// Docker options of [testContainerArgs]: everything before the script.
  List<String> get _options =>
      testContainerArgs.sublist(0, testContainerArgs.indexOf('-c'));

  bool get mountsDockerSocket =>
      _options.any((a) => a.contains('docker.sock') || a == '--privileged');

  /// A docker client in the test container: mounted from the runner, built
  /// into the builder image, or installed by the container script.
  bool get hasDockerClient {
    final mounted = _options.any(
      (a) => a
          .split(RegExp('[:,=]'))
          .any((part) => part.startsWith('/') && part.endsWith('/docker')),
    );
    final install = RegExp(
      r'docker-ce-cli|docker-cli|docker\.io\b|--from=docker:|'
      r'download\.docker\.com',
    );
    return mounted ||
        container.any((c) => c.args.any(install.hasMatch)) ||
        install.hasMatch(
          File('${repoRoot.path}/Dockerfile.builder').readAsStringSync(),
        );
  }

  /// The address of a Hasura service on the runner, if one is handed over.
  bool get hasHasuraServiceAddress => environments.any(
    (env) => env.entries.any(
      (e) => e.key.contains('HASURA') && e.value.startsWith('http'),
    ),
  );

  /// The distinct environments the container's tools run with, without what
  /// the simulation itself or a single command (pool size) adds.
  List<Map<String, String>> get environments {
    const noise = {
      'PATH',
      'HOME',
      'PWD',
      'OLDPWD',
      'SHLVL',
      '_',
      'TENTURA_TEST_PG_POOL_SIZE',
    };
    final distinct = <String, Map<String, String>>{};
    for (final call in container) {
      // For the pg shards only the test runs matter.
      if (target.startsWith('pg-') && !_isDartTest(call)) continue;
      final env = {
        for (final key in call.environment.keys.toList()..sort())
          if (!noise.contains(key)) key: call.environment[key]!,
      };
      distinct[jsonEncode(env)] = env;
    }
    return distinct.values.toList();
  }

  List<ToolCall> get dartTests => container.where(_isDartTest).toList();

  static bool _isDartTest(ToolCall call) =>
      call.tool == 'dart' && call.args.isNotEmpty && call.args.first == 'test';
}

YamlMap loadPipeline() =>
    loadYaml(
          File(
            '${repoRoot.path}/.github/workflows/pipeline.yml',
          ).readAsStringSync(),
        )
        as YamlMap;

/// Executes the `run` steps of `test-shards` for [target]. With
/// [failingPull], `docker pull` of an image containing that text fails.
Future<ShardRun> runShard(String target, {String failingPull = ''}) async {
  final workflow = loadPipeline();
  final job = (workflow['jobs'] as YamlMap)['test-shards'] as YamlMap;
  final steps = (job['steps'] as YamlList).cast<YamlMap>();
  final temp = Directory.systemTemp.createTempSync('tentura_ci_shard_');
  try {
    final runnerBin = _fakeTools(temp, 'runner', [
      'apt-get',
      'curl',
      'docker',
      'node',
      'sudo',
      'wget',
    ]);
    final githubEnv = File('${temp.path}/github_env')..createSync();
    final context = <String, String>{
      'matrix.target': target,
      'matrix.package': _matrix[target]!['package']!,
      'matrix.shard': _matrix[target]!['shard']!,
      'github.workspace': repoRoot.path,
      'github.event_name': 'push',
      'github.run_attempt': '1',
      'needs.changes.outputs.server': 'full',
      'needs.changes.outputs.client': 'full',
    };
    Map<String, String> resolveEnv(Object? yaml) {
      final result = <String, String>{};
      for (final entry in (yaml as YamlMap? ?? YamlMap()).entries) {
        result['${entry.key}'] = _interpolate('${entry.value}', context);
        context['env.${entry.key}'] = result['${entry.key}']!;
      }
      return result;
    }

    final jobEnv = {
      ...resolveEnv(workflow['env']),
      ...resolveEnv(job['env']),
    };
    final executed = <ExecutedStep>[];
    var testStepIndex = -1;
    var container = <ToolCall>[];
    for (var index = 0; index < steps.length; index++) {
      final step = steps[index];
      final exported = _parseGithubEnv(githubEnv.readAsStringSync());
      for (final e in exported.entries) {
        context['env.${e.key}'] = e.value;
      }
      final stepEnv = resolveEnv(step['env']);
      final condition = step['if'];
      if (condition != null && !_truthy(_evaluate('$condition', context))) {
        continue;
      }
      final run = step['run'] as String?;
      if (run == null) continue;
      final name = '${step['name']}';
      final calls = Directory('${temp.path}/calls_$index')..createSync();
      final shell = step['shell'] == 'bash'
          ? ['-eo', 'pipefail', '-c']
          : ['-e', '-c'];
      final result = await Process.run(
        '/bin/bash',
        [...shell, _interpolate(run, context)],
        workingDirectory: repoRoot.path,
        includeParentEnvironment: false,
        environment: {
          'PATH': '${runnerBin.path}:/usr/bin:/bin',
          'HOME': temp.path,
          'CI': 'true',
          'GITHUB_ACTIONS': 'true',
          'GITHUB_ENV': githubEnv.path,
          'GITHUB_OUTPUT': '${temp.path}/github_output',
          'GITHUB_WORKSPACE': repoRoot.path,
          ...jobEnv,
          ...exported,
          ...stepEnv,
          'FAKE_CALLS': calls.path,
          'FAKE_FAILING_PULL': failingPull,
        },
      );
      final docker = _readCalls(
        calls,
      ).where((c) => c.tool == 'docker').toList();
      executed.add((
        index: index,
        name: name,
        exitCode: result.exitCode,
        continueOnError:
            step['continue-on-error'] != null &&
                '${step['continue-on-error']}' != 'false' ||
            job['continue-on-error'] != null,
        output: '${result.stdout}${result.stderr}',
        docker: docker,
      ));
      if (name == testStepName) {
        testStepIndex = index;
        final started = docker.where(
          (c) => c.args.firstOrNull == 'run' && c.args.contains('-c'),
        );
        if (result.exitCode != 0 || started.isEmpty) {
          throw StateError(
            'The test step of $target started no container: ${result.stderr}',
          );
        }
        container = await _runContainer(temp, started.last);
      }
    }
    if (testStepIndex < 0) throw StateError('No step "$testStepName"');
    return ShardRun._(target, executed, testStepIndex, container);
  } finally {
    temp.deleteSync(recursive: true);
  }
}

Future<List<ToolCall>> _runContainer(Directory temp, ToolCall started) async {
  final args = started.args;
  final scriptAt = args.indexOf('-c');
  final environment = <String, String>{};
  void addEnv(String spec) {
    final equals = spec.indexOf('=');
    if (equals >= 0) {
      environment[spec.substring(0, equals)] = spec.substring(equals + 1);
    } else if (started.environment[spec] case final String value) {
      environment[spec] = value;
    }
  }

  for (var i = 0; i < scriptAt; i++) {
    if (args[i] == '--env' || args[i] == '-e') {
      addEnv(args[++i]);
    } else if (args[i].startsWith('--env=')) {
      addEnv(args[i].substring('--env='.length));
    }
  }

  final app = Directory('${temp.path}/app');
  for (final dir in [
    'packages/server',
    'packages/client',
    'packages/tentura_lints',
    'scripts',
  ]) {
    Directory('${app.path}/$dir').createSync(recursive: true);
  }
  final bin = _fakeTools(temp, 'container', [
    'apt-get',
    'bash',
    'curl',
    'dart',
    'docker',
    'flutter',
    'git',
    'node',
    'npm',
    'python3',
    'rg',
  ]);
  final calls = Directory('${temp.path}/container_calls')..createSync();
  final script = args[scriptAt + 1].replaceAll(
    RegExp(r'''(?<![\w.])/app(?=[/"'\s]|$)'''),
    app.path,
  );
  final result = await Process.run(
    '/bin/bash',
    ['-c', script],
    workingDirectory: app.path,
    includeParentEnvironment: false,
    environment: {
      ...environment,
      'PATH': '${bin.path}:/usr/bin:/bin',
      'HOME': temp.path,
      'FAKE_CALLS': calls.path,
    },
  );
  if (result.exitCode != 0) {
    throw StateError(
      'The container script failed (${result.exitCode}): '
      '${result.stdout}${result.stderr}',
    );
  }
  return _readCalls(calls);
}

/// Shell stand-ins that record their arguments and environment.
Directory _fakeTools(Directory temp, String name, List<String> tools) {
  final bin = Directory('${temp.path}/$name/bin')..createSync(recursive: true);
  for (final tool in tools) {
    final body = switch (tool) {
      'sudo' => r'exec "$@"',
      'rg' => 'exit 1',
      // Stands for the test file selection scripts.
      'python3' => 'echo test/selected_pg_test.dart',
      'docker' =>
        r'''
image=""
case " $* " in
  *" run "*) ;;
  *" pull "*) image="$*" ;;
esac
if [ -n "$image" ] && [ -n "${FAKE_FAILING_PULL:-}" ]; then
  case "$image" in *"$FAKE_FAILING_PULL"*) exit 1 ;; esac
fi''',
      _ => '',
    };
    final file = File('${bin.path}/$tool')
      ..writeAsStringSync('''
#!/bin/sh
n=\$(ls "\$FAKE_CALLS" | wc -l)
call="\$FAKE_CALLS/\$(printf %06d "\$n")"
mkdir "\$call"
echo $tool > "\$call/tool"
: > "\$call/args"
[ \$# -eq 0 ] || printf '%s\\0' "\$@" > "\$call/args"
env -0 > "\$call/env"
$body
''');
    Process.runSync('chmod', ['+x', file.path]);
  }
  return bin;
}

List<ToolCall> _readCalls(Directory calls) {
  List<String> split(File file) {
    final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    return text.isEmpty
        ? []
        : text.substring(0, text.length - 1).split('\u0000');
  }

  final directories = calls.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final call in directories)
      (
        tool: File('${call.path}/tool').readAsStringSync().trim(),
        args: split(File('${call.path}/args')),
        environment: {
          for (final entry in split(File('${call.path}/env')))
            if (entry.contains('='))
              entry.substring(0, entry.indexOf('=')): entry.substring(
                entry.indexOf('=') + 1,
              ),
        },
      ),
  ];
}

Map<String, String> _parseGithubEnv(String text) {
  final result = <String, String>{};
  final lines = const LineSplitter().convert(text);
  for (var i = 0; i < lines.length; i++) {
    final heredoc = RegExp(r'^(\w+)<<(.+)$').firstMatch(lines[i]);
    if (heredoc != null) {
      final value = <String>[];
      while (++i < lines.length && lines[i] != heredoc[2]) {
        value.add(lines[i]);
      }
      result[heredoc[1]!] = value.join('\n');
    } else if (lines[i].contains('=')) {
      final equals = lines[i].indexOf('=');
      result[lines[i].substring(0, equals)] = lines[i].substring(equals + 1);
    }
  }
  return result;
}

String _interpolate(String text, Map<String, String> context) =>
    text.replaceAllMapped(RegExp(r'\$\{\{(.*?)\}\}', dotAll: true), (m) {
      final value = _evaluate(m[1]!, context);
      return value == null ? '' : '$value';
    });

bool _truthy(Object? value) =>
    value != null && value != false && value != '' && value != 0;

/// The subset of the GitHub Actions expression language used for conditions
/// and interpolation.
Object? _evaluate(String source, Map<String, String> context) {
  var text = source.trim();
  if (text.startsWith(r'${{') && text.endsWith('}}')) {
    text = text.substring(3, text.length - 2);
  }
  final tokens = RegExp(
    r"'(?:[^']|'')*'|&&|\|\||==|!=|[!(),]|[\w.\-]+",
  ).allMatches(text).map((m) => m[0]!).toList();
  var at = 0;
  bool take(String token) {
    if (at >= tokens.length || tokens[at] != token) return false;
    at++;
    return true;
  }

  late Object? Function() or;
  Object? primary() {
    if (take('!')) return !_truthy(primary());
    if (take('(')) {
      final value = or();
      take(')');
      return value;
    }
    final token = tokens[at++];
    if (token.startsWith("'")) {
      return token.substring(1, token.length - 1).replaceAll("''", "'");
    }
    if (take('(')) {
      final args = <Object?>[];
      while (!take(')')) {
        args.add(or());
        take(',');
      }
      String arg(int i) => '${args[i] ?? ''}';
      return switch (token) {
        'startsWith' => arg(0).startsWith(arg(1)),
        'endsWith' => arg(0).endsWith(arg(1)),
        'contains' => arg(0).contains(arg(1)),
        'always' || 'success' => true,
        'failure' || 'cancelled' => false,
        'hashFiles' => 'hash',
        'format' => arg(0).replaceAllMapped(
          RegExp(r'\{(\d+)\}'),
          (m) => arg(int.parse(m[1]!) + 1),
        ),
        _ => throw StateError('Unsupported workflow function $token'),
      };
    }
    if (token == 'true' || token == 'false') return token == 'true';
    return context[token] ?? '';
  }

  Object? comparison() {
    var value = primary();
    while (true) {
      if (take('==')) {
        value = '$value' == '${primary()}';
      } else if (take('!=')) {
        value = '$value' != '${primary()}';
      } else {
        return value;
      }
    }
  }

  Object? and() {
    var value = comparison();
    while (take('&&')) {
      final right = comparison();
      if (_truthy(value)) value = right;
    }
    return value;
  }

  or = () {
    var value = and();
    while (take('||')) {
      final right = and();
      if (!_truthy(value)) value = right;
    }
    return value;
  };
  return or();
}
