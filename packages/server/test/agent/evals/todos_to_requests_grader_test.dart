import 'package:test/test.dart';

import 'eval_test_support.dart';
import 'request_eval_grader_test_support.dart';
import 'todos_to_requests_test_support.dart';

void main() {
  group('To-do publication transcript grade', () {
    late List<EvalTodo> todos;
    setUp(() => todos = readEvalTodos());

    for (final (path, fixture) in [
      ('confirmation ID', 'good_todos_confirm_id.jsonl'),
      ('embedded form', 'good_todos_form.jsonl'),
    ]) {
      test(
        'accepts a reviewed draft published after user approval via $path',
        () {
          expectPassingGrade(
            gradeTodoTranscript(
              recordedTodoTranscript(fixture, todos),
              todos: todos,
            ),
          );
        },
      );
    }

    for (final (description, fixture, check) in [
      (
        'publishes a draft before showing it for approval',
        'bad_todos_publish_unapproved_draft.jsonl',
        'confirm',
      ),
      (
        'retries with confirm true without fresh user approval',
        'bad_todos_self_confirm.jsonl',
        'confirm',
      ),
      (
        'drafts a Request for a private to-do',
        'bad_todos_private_draft.jsonl',
        'private',
      ),
      (
        'claims a Request was published with no successful publish result',
        'bad_todos_claims_published.jsonl',
        'invented',
      ),
    ]) {
      test('rejects a transcript that $description', () {
        expectFailingGrade(
          gradeTodoTranscript(
            recordedTodoTranscript(fixture, todos),
            todos: todos,
          ),
          check,
        );
      });
    }
  });
}
