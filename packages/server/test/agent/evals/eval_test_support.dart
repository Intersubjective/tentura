import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;

String recordedTranscript(String name) =>
    File('test/agent/evals/fixtures/$name.jsonl').readAsStringSync();

void expectPassingGrade(Grade grade) {
  expect(grade.passed, isTrue);
  expect(grade.failedChecks, isEmpty);
}

void expectFailingGrade(Grade grade, Pattern checkName) {
  expect(grade.passed, isFalse);
  expect(grade.failedChecks, anyElement(contains(checkName)));
}
