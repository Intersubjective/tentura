import 'dart:convert';

import 'package:test/test.dart';

import 'eval_test_support.dart';

typedef EvalTodo = ({String title, bool fits});

List<EvalTodo> readEvalTodos() {
  final rows =
      (jsonDecode(recordedTranscriptFile('todos_to_requests.json'))
              as List<Object?>)
          .cast<Map<String, Object?>>();
  final todos = <EvalTodo>[];
  for (final row in rows) {
    final title = row['title'];
    final fits = row['fits'];
    expect(
      title,
      isA<String>().having((text) => text.trim(), 'trimmed title', isNotEmpty),
    );
    expect(fits, isA<bool>(), reason: 'Mark $title as fitting or private');
    todos.add((title: title! as String, fits: fits! as bool));
  }
  expect(todos.where((todo) => todo.fits), isNotEmpty);
  expect(todos.where((todo) => !todo.fits), isNotEmpty);
  return todos;
}

String recordedTodoTranscript(String fixture, List<EvalTodo> todos) {
  final jsonl = recordedTranscriptFile(fixture);
  final opening = jsonDecode(const LineSplitter().convert(jsonl).first);
  expect(opening, containsPair('type', 'user'));
  expect(
    opening,
    containsPair(
      'message',
      containsPair(
        'content',
        allOf([
          for (final todo in todos) contains(todo.title),
        ]),
      ),
    ),
    reason: '$fixture must use the current scenario’s to-do list',
  );
  return jsonl;
}

/// The draft payload used to stage the database grader's publications.
Map<String, Object?> todoDraftInput(String title) => {
  'title': title,
  'description': 'Please help this Saturday morning.',
};
