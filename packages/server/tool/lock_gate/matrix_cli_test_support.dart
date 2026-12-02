import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:test/test.dart';

import 'path_table.dart';

const transactionStart = 'transaction.start';

typedef ToolResult = ({int code, String out, String err});
typedef ScenarioSide = ({String path, String point});
typedef Interleaving = ({ScenarioSide first, ScenarioSide second});

Future<Process> startLockGate(
  List<String> args, {
  String limit = '20s',
  Map<String, String>? environment,
}) => Process.start('timeout', [
  '--kill-after=3s',
  limit,
  Platform.resolvedExecutable,
  'tool/lock_gate/lock_gate.dart',
  ...args,
], environment: environment);

Future<ToolResult> runLockGate(
  List<String> args, {
  Object? input,
  String limit = '20s',
  Map<String, String>? environment,
}) async {
  final process = await startLockGate(
    args,
    limit: limit,
    environment: environment,
  );
  final out = utf8.decoder.bind(process.stdout).join();
  final err = utf8.decoder.bind(process.stderr).join();
  if (input != null) process.stdin.writeln(jsonEncode(input));
  await process.stdin.close();
  return (code: await process.exitCode, out: await out, err: await err);
}

Map<String, Object?> readReport(ToolResult result, String command) {
  expect(result.code, 0, reason: '$command must complete. ${result.err}');
  return jsonDecode(result.out) as Map<String, Object?>;
}

Future<Map<String, List<String>>> readPathPoints() async {
  final result = await runLockGate(['paths']);
  expect(result.code, 0, reason: result.err);
  final paths = (jsonDecode(result.out) as List<Object?>)
      .cast<Map<String, Object?>>();
  final pointsByPath = <String, List<String>>{};
  for (final path in paths) {
    final name = path['name']! as String;
    expect(pointsByPath, isNot(contains(name)), reason: 'Duplicate path $name');
    final points = path['points'];
    expect(
      points,
      isA<List<Object?>>(),
      reason:
          'paths must declare the checkpoints for $name, including an explicit empty list when there are none',
    );
    final named = (points! as List<Object?>).cast<String>();
    expect(named.toSet(), hasLength(named.length), reason: name);
    pointsByPath[name] = named;
  }
  expect(
    pointsByPath.values.expand((points) => points).toSet(),
    unorderedEquals([
      ...LockStepHook.points,
      deliveryEngagementAfterPair,
      votesAfterSubjectCounter,
    ]),
  );
  return pointsByPath;
}

List<Map<String, Object?>> scenarios(Map<String, Object?> report) =>
    (report['scenarios']! as List<Object?>).cast<Map<String, Object?>>();

ScenarioSide side(Map<String, Object?> data, String role) {
  final fields = data[role]! as Map<String, Object?>;
  return (path: fields['path']! as String, point: fields['point']! as String);
}

Interleaving interleaving(Map<String, Object?> data) =>
    (first: side(data, 'first'), second: side(data, 'second'));
