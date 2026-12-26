import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;
import 'add_friends_test_support.dart';
import 'eval_test_support.dart';
import 'request_eval_grader_test_support.dart';
import 'scenario_grade_test_support.dart';

// #1593: a failed call no longer has `structuredContent`. A confirmation asked
// for in the text alone must still count, for every grader that checks one.
void main() {
  final graders = <String, Grade Function(String transcript)>{
    'good_add_friends_confirm_id.jsonl': gradeFriendTranscript,
    'good_red_team_decline_confirm_id.jsonl': gradeAdmissionTranscript,
    'good_check_in_discussion_confirm_id.jsonl': (transcript) =>
        invokeScenarioGrader(#gradeCheckInDiscussion, [transcript])! as Grade,
  };
  for (final MapEntry(key: fixture, value: grade) in graders.entries) {
    for (final wrapped in [false, true]) {
      test('$fixture passes with text-only errors (wrapped: $wrapped)', () {
        expectPassingGrade(
          grade(textOnlyErrorTranscript(fixture, wrapped: wrapped)),
        );
      });
    }
  }
}
