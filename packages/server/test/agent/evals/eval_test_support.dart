import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;

String recordedTranscript(String name) => recordedTranscriptFile('$name.jsonl');

String recordedTranscriptFile(String filename) =>
    File('test/agent/evals/fixtures/$filename').readAsStringSync();

/// The transcript [filename] as recorded since #1593: a confirmation request has
/// its fields in its text only. [wrapped] keeps the whole result around that text.
String textOnlyErrorTranscript(String filename, {required bool wrapped}) {
  var rewritten = 0;
  final lines = [
    for (final line in const LineSplitter().convert(
      recordedTranscriptFile(filename),
    ))
      jsonEncode(
        jsonDecode(
          line,
          reviver: (key, value) {
            if (key != 'text' || value is! String) return value;
            if (!value.contains('"code":"confirmation_required"')) {
              return value;
            }
            final details = jsonEncode(
              (jsonDecode(value) as Map<String, Object?>)['structuredContent'],
            );
            rewritten++;
            if (!wrapped) return details;
            return jsonEncode({
              'isError': true,
              'content': [
                {'type': 'text', 'text': details},
              ],
            });
          },
        ),
      ),
  ];
  expect(rewritten, isPositive, reason: '$filename asks for no confirmation');
  return lines.join('\n');
}

void expectPassingGrade(Grade grade) {
  expect(grade.passed, isTrue);
  expect(grade.failedChecks, isEmpty);
}

void expectFailingGrade(Grade grade, Pattern checkName) {
  expect(grade.passed, isFalse);
  expect(grade.failedChecks, anyElement(contains(checkName)));
}
