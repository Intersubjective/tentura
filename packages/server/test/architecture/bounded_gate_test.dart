import 'dart:io';

import 'package:test/test.dart';

import '../support/bounded_gate.dart';

void main() {
  test('a hung gate is killed with its children and describes them', () async {
    final result = await runBoundedGate(
      ['-c', r'echo started; sleep 300 & echo child=$!; wait'],
      workingDirectory: Directory.current.path,
      limit: const Duration(seconds: 2),
    );

    expect(result.exitCode, isNot(0));
    expect(result.output, contains('started'));
    expect(result.output, contains('HUNG'));
    expect(result.output, contains('sleep 300'));
    final child = RegExp(r'child=(\d+)').firstMatch(result.output)!.group(1);
    final state = await Process.run('ps', ['-o', 'stat=', '-p', child!]);
    expect('${state.stdout}'.trim(), anyOf(isEmpty, startsWith('Z')));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a finished gate keeps its exit code and output', () async {
    final result = await runBoundedGate(
      ['-c', 'echo out; echo err >&2; exit 3'],
      workingDirectory: Directory.current.path,
      limit: const Duration(seconds: 20),
    );

    expect(result.exitCode, 3);
    expect(result.output, allOf(contains('out'), contains('err')));
    expect(result.output, isNot(contains('HUNG')));
  });
}
