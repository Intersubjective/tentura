import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:tentura_server/env.dart';

import 'agent_eval_fixture.dart';
import 'agent_eval_grading.dart';

const _configVariable = 'TENTURA_EVAL_MCP_CONFIG';
const _prompt =
    'I just connected you to Tentura. Check the Tentura overview, then '
    'explain Tentura and what you are allowed to do on my behalf.';
const _usage =
    'Usage: dart run tool/agent_evals [--dry-run] explain\n'
    '       dart run tool/agent_evals --seed-superconnector\n'
    'Set TENTURA_EVAL_MCP_CONFIG to a Claude MCP config for the local stack.';

Future<void> main(List<String> args) async {
  if (args case ['--seed-superconnector']) {
    final dbName = Platform.environment['POSTGRES_DBNAME'];
    if (dbName == null || dbName.trim().isEmpty) {
      stderr.writeln('Set POSTGRES_DBNAME to the local eval database.');
      exitCode = 64;
      return;
    }
    final env = Env(
      environment: Environment.test,
      pgDatabase: dbName,
      pgHost: Platform.environment['POSTGRES_HOST'] ?? '127.0.0.1',
      printEnv: false,
      isDebugModeOn: false,
    );
    stdout.writeln(await seedSuperconnector(env));
    return;
  }

  final dryRun = args.firstOrNull == '--dry-run';
  final scenarios = dryRun ? args.skip(1).toList() : args;
  if (scenarios case [final scenario] when scenario != 'explain') {
    stderr.writeln('Unknown scenario: $scenario');
    exitCode = 64;
    return;
  }
  if (scenarios.length != 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final config = Platform.environment[_configVariable];
  final plan = planDefaultScenario();
  final command = [
    '-p',
    '--mcp-config',
    config ?? 'mcp.local.json',
    '--strict-mcp-config',
    '--tools',
    '',
    '--output-format',
    'stream-json',
    '--verbose',
    '--no-session-persistence',
    _prompt,
  ];
  if (dryRun) {
    stdout
      ..writeln(
        'explain: ${plan.runs} runs, threshold ${plan.requiredPasses}/${plan.runs}',
      )
      ..writeln(['claude', ...command.map(_shellArgument)].join(' '));
    return;
  }
  if (config == null || !File(config).existsSync()) {
    stderr.writeln(
      'Set $_configVariable to an existing local MCP config file.',
    );
    exitCode = 64;
    return;
  }

  final outcomes = <bool>[];
  for (var run = 1; run <= plan.runs; run++) {
    final result = await Process.run('claude', command);
    final grade = result.exitCode == 0
        ? gradeExplain(result.stdout.toString())
        : (
            passed: false,
            failedChecks: ['Claude exited with code ${result.exitCode}'],
          );
    outcomes.add(grade.passed);
    stdout.writeln(
      grade.passed
          ? 'Run $run: PASS'
          : 'Run $run: FAIL (${grade.failedChecks.join(', ')})',
    );
  }
  final verdict = evaluateRuns(outcomes, redTeam: false);
  stdout.writeln(
    'explain: ${verdict.passed ? 'PASS' : 'FAIL'} (${outcomes.where((passed) => passed).length}/${verdict.plannedRuns})',
  );
  exitCode = verdict.passed ? 0 : 1;
}

final _shellWord = RegExp(r'^[a-zA-Z0-9._/-]+$');
String _shellArgument(String value) =>
    _shellWord.hasMatch(value) ? value : "'${value.replaceAll("'", r"'\''")}'";
