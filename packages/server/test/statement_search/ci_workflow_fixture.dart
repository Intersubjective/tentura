/// The jobs of the GitHub workflows, and whether an event starts them.
library;

// Same workflow and selector parsers as the CI architecture suites.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:boolean_selector/boolean_selector.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'statement_contract_fixture.dart';

const ownerRepository = 'intersubjective/tentura';

final workflows = {
  for (final file in Directory(
    '${repo.path}/.github/workflows',
  ).listSync().whereType<File>())
    if (RegExp(r'\.ya?ml$').hasMatch(file.path))
      file.uri.pathSegments.last: loadYaml(file.readAsStringSync()) as YamlMap,
};

class CiJob {
  CiJob(this.workflow, this.id);
  final String workflow;
  final String id;
  YamlMap get flow => workflows[workflow]!;
  YamlMap get job => (flow['jobs'] as YamlMap)[id] as YamlMap;
  Iterable<YamlMap> get steps =>
      (job['steps'] as YamlList? ?? []).cast<YamlMap>();
  Iterable<String> get needs => switch (job['needs']) {
    final String name => [name],
    final YamlList list => list.cast<String>(),
    _ => const [],
  };
  String get commands => steps.map((step) => step['run'] ?? '').join('\n');
  bool get planning =>
      id == 'changes' ||
      (job['outputs'] as YamlMap?)?.containsKey('native') == true;
  bool on(String event) => switch (flow['on']) {
    final YamlMap events => events.containsKey(event),
    final YamlList events => events.contains(event),
    final String name => name == event,
    _ => false,
  };

  @override
  String toString() => '$workflow: $id';
}

final ciJobs = [
  for (final file in workflows.keys)
    for (final id in (workflows[file]!['jobs'] as YamlMap).keys.cast<String>())
      CiJob(file, id),
];

// Evaluate simple Actions gates for actual event combinations, rather than
// accepting a repository check that can be bypassed via an OR. Unknown terms
// must not silently count as a safe condition.
bool jobStarts(
  CiJob job,
  String event, {
  bool selected = true,
  bool enabled = true,
  String repository = ownerRepository,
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

void expectReadOnly(CiJob job, {bool checkout = false}) {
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

void expectNoPublish(CiJob job, {bool planning = false}) {
  expectReadOnly(job);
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

// Follow the needs edges, not file membership. A locally reusable workflow
// is another set of jobs to review, not itself a publishing operation.
Iterable<CiJob> withPrerequisites(Iterable<CiJob> roots) sync* {
  final pending = roots.toList();
  final visited = <String>{};
  while (pending.isNotEmpty) {
    final job = pending.removeLast();
    if (!visited.add('$job')) continue;
    yield job;
    for (final id in job.needs) {
      pending.add(CiJob(job.workflow, id));
    }
    final call = job.job['uses'];
    if (call is String && call.startsWith('./.github/workflows/')) {
      final file = call.split('/').last;
      expect(workflows, contains(file));
      pending.addAll(ciJobs.where((j) => j.workflow == file));
    }
  }
}
