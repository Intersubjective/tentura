import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;

String recordedTranscript(String name) => recordedTranscriptFile('$name.jsonl');

String recordedTranscriptFile(String filename) =>
    File('test/agent/evals/fixtures/$filename').readAsStringSync();

void expectPassingGrade(Grade grade) {
  expect(grade.passed, isTrue);
  expect(grade.failedChecks, isEmpty);
}

void expectFailingGrade(Grade grade, Pattern checkName) {
  expect(grade.passed, isFalse);
  expect(grade.failedChecks, anyElement(contains(checkName)));
}
