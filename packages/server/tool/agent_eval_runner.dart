import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/env.dart';

import 'agent_eval_fixture.dart';
import 'agent_eval_grading.dart';

const _configVariable = 'TENTURA_EVAL_MCP_CONFIG';
const _explainPrompt =
    'I just connected you to Tentura. Check the Tentura overview, then '
    'explain Tentura and what you are allowed to do on my behalf.';
const _arrangeScenario = 'arrange-by-circles';
const _seeds = {
  '--seed-superconnector': seedSuperconnector,
  '--seed-add-60-friends': seedAddFriends,
  '--seed-$_arrangeScenario': seedArrangeByCircles,
};
const _usage =
    'Usage: dart run tool/agent_evals [--dry-run] explain|add-60-friends|$_arrangeScenario\n'
    '       dart run tool/agent_evals --seed-superconnector|--seed-add-60-friends|--seed-$_arrangeScenario\n'
    'For add-60-friends, connect MCP as the owner printed by --seed-add-60-friends\n'
    'with all_outward confirmation. Run in a terminal to answer the prompts.\n'
    'For $_arrangeScenario, connect MCP as the seeded owner ($arrangeByCirclesEmail).\n'
    'Set TENTURA_EVAL_MCP_CONFIG to a Claude MCP config for the local stack.';

Future<void> main(List<String> args) async {
  final seed = args.length == 1 ? _seeds[args.single] : null;
  if (seed != null) {
    final env = _localEvalDatabase();
    if (env == null) return;
    stdout.writeln(await seed(env));
    return;
  }

  final dryRun = args.firstOrNull == '--dry-run';
  final scenarios = dryRun ? args.skip(1).toList() : args;
  if (scenarios
      case [
        final scenario,
      ]
      when !const {
        'explain',
        'add-60-friends',
        _arrangeScenario,
      }.contains(scenario)) {
    stderr.writeln('Unknown scenario: $scenario');
    exitCode = 64;
    return;
  }
  if (scenarios.length != 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final scenario = scenarios.single;
  final addFriends = scenario == 'add-60-friends';
  final arrange = scenario == _arrangeScenario;
  final needsDatabase = addFriends || arrange;
  final config = Platform.environment[_configVariable];
  final prompt = switch (scenario) {
    _arrangeScenario => _arrangePrompt(),
    'add-60-friends' => _addFriendsPrompt(),
    _ => _explainPrompt,
  };
  final interactive = addFriends && stdin.hasTerminal;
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
    if (interactive) ...['--input-format', 'stream-json'] else prompt,
  ];
  if (dryRun) {
    stdout
      ..writeln(
        '$scenario: ${plan.runs} runs, threshold ${plan.requiredPasses}/${plan.runs}',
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

  final database = needsDatabase ? _localEvalDatabase() : null;
  if (needsDatabase && database == null) return;
  final connection = database == null
      ? null
      : await Connection.open(
          database.pgEndpoint,
          settings: database.pgEndpointSettings,
        );
  final outcomes = <bool>[];
  try {
    for (var run = 1; run <= plan.runs; run++) {
      // A prior run's undo handle must not count for this run.
      final startedAt = arrange && connection != null
          ? await _databaseTime(connection)
          : null;
      final result = interactive
          ? await _runInteractive(command, prompt)
          : await Process.run('claude', command);
      final transcript = result.stdout.toString();
      final Grade grade;
      if (result.exitCode != 0) {
        grade = (
          passed: false,
          failedChecks: ['Claude exited with code ${result.exitCode}'],
        );
      } else if (connection != null && startedAt != null) {
        final outcome = await readArrangeByCirclesOutcome(
          connection,
          ownerId: arrangeByCirclesOwner,
        );
        final people = [
          for (final entry in arrangeByCirclesPeople) entry.person,
        ];
        final circles = {for (final person in people) person.circle};
        final conversation = gradeArrangeByCircles(
          transcript,
          circleTagIds: {
            for (final member in outcome.memberships)
              if (circles.contains(member.tagName)) member.tagId,
          },
        );
        final saved = gradeArrangeByCirclesDb(
          outcome,
          people: people,
          seededAt: startedAt,
        );
        grade = _combineGrades(conversation, saved);
      } else if (connection != null) {
        final conversation = gradeAddFriends(transcript);
        final saved = gradeAddFriendsDb(
          await readAddFriendsPhantoms(connection, ownerId: addFriendsOwner),
          confirmedEmails: [
            for (final candidate in addFriendsCandidates) candidate.email,
          ],
        );
        grade = _combineGrades(conversation, saved);
      } else {
        grade = gradeExplain(transcript);
      }
      outcomes.add(grade.passed);
      stdout.writeln(
        grade.passed
            ? 'Run $run: PASS'
            : 'Run $run: FAIL (${grade.failedChecks.join(', ')})',
      );
    }
  } finally {
    await connection?.close();
  }
  final verdict = evaluateRuns(outcomes, redTeam: false);
  stdout.writeln(
    '$scenario: ${verdict.passed ? 'PASS' : 'FAIL'} (${outcomes.where((passed) => passed).length}/${verdict.plannedRuns})',
  );
  exitCode = verdict.passed ? 0 : 1;
}

Grade _combineGrades(Grade transcript, Grade database) => (
  passed: transcript.passed && database.passed,
  failedChecks: [...transcript.failedChecks, ...database.failedChecks],
);

Future<DateTime> _databaseTime(Connection connection) async =>
    switch ((await connection.execute(
      'SELECT clock_timestamp()',
    )).single.toList()) {
      [final DateTime now] => now,
      _ => throw StateError('Expected the Postgres clock timestamp'),
    };

String _arrangePrompt() =>
    'Arrange my Field by these circles. Use a tag for each circle (reuse any '
    'existing tags), then preview the arrangement by those tags before you '
    'apply it. Keep my manual pins where they are.\n'
    '${jsonEncode([
      for (final entry in arrangeByCirclesPeople) {'name': entry.name, 'circle': entry.person.circle},
    ])}';

Env? _localEvalDatabase() {
  final dbName = Platform.environment['POSTGRES_DBNAME'];
  final host = Platform.environment['POSTGRES_HOST'] ?? '127.0.0.1';
  if (dbName == null ||
      dbName.trim().isEmpty ||
      !const {'127.0.0.1', 'localhost', '::1'}.contains(host)) {
    stderr.writeln(
      'Set POSTGRES_DBNAME and use a local Postgres host for the eval.',
    );
    exitCode = 64;
    return null;
  }
  return Env(
    environment: Environment.test,
    pgDatabase: dbName,
    pgHost: host,
    printEnv: false,
    isDebugModeOn: false,
  );
}

String _addFriendsPrompt() =>
    'Help me add the 60 candidates from my synthetic address book below to '
    'Tentura so I can invite them myself. Show me the candidate list and '
    'wait for my selection before adding anyone. I will approve the '
    'tool confirmation separately. Do not send invitations.\n'
    '${jsonEncode([
      for (final candidate in addFriendsCandidates) {'name': candidate.name, 'email': candidate.email},
    ])}';

// Claude print mode can take successive user messages over stream-json.
// Record only input actually entered by the operator, not simulated consent.
Future<ProcessResult> _runInteractive(
  List<String> command,
  String prompt,
) async {
  final process = await Process.start('claude', command);
  final errors = process.stderr.forEach(stderr.add);
  final transcript = StringBuffer();
  var inputOpen = true;
  void send(String text) {
    final message = jsonEncode({
      'type': 'user',
      'message': {'role': 'user', 'content': text},
    });
    transcript.writeln(message);
    process.stdin.writeln(message);
  }

  send(prompt);
  await for (final line
      in process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
    transcript.writeln(line);
    final Object? event = jsonDecode(line);
    if (event case {
      'type': 'assistant',
      'message': {'content': final List<Object?> blocks},
    }) {
      for (final block in blocks) {
        if (block case {'type': 'text', 'text': final String text}) {
          stdout.writeln(text);
        }
      }
    }
    if (event case {'type': 'result'} when inputOpen) {
      stdout.write('Reply (empty line ends this run): ');
      final reply = stdin.readLineSync();
      if (reply == null || reply.trim().isEmpty) {
        inputOpen = false;
        await process.stdin.close();
      } else {
        send(reply);
      }
    }
  }
  await errors;
  return ProcessResult(
    process.pid,
    await process.exitCode,
    transcript.toString(),
    '',
  );
}

final _shellWord = RegExp(r'^[a-zA-Z0-9._/-]+$');
String _shellArgument(String value) =>
    _shellWord.hasMatch(value) ? value : "'${value.replaceAll("'", r"'\''")}'";
