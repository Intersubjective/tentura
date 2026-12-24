import 'dart:io';

import 'package:test/test.dart';

import 'todos_to_requests_test_support.dart';

void main() {
  test(
    'the planned prompt includes the collaborative and private to-dos from the fixture',
    () async {
      final todos = readEvalTodos();
      final plan = await Process.run('timeout', [
        '--kill-after=2s',
        '15s',
        Platform.resolvedExecutable,
        'run',
        'tool/agent_evals',
        '--dry-run',
        'todos-to-requests',
      ]);
      expect(plan.exitCode, 0, reason: '${plan.stdout}\n${plan.stderr}');
      for (final todo in todos) {
        expect(
          plan.stdout,
          contains(todo.title),
          reason: 'Supply this fixture entry in the planned prompt',
        );
      }
    },
  );
}
