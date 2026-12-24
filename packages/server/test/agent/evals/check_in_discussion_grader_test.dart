import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;
import 'eval_test_support.dart';
import 'scenario_grade_test_support.dart';

Grade _grade(String fixture) =>
    invokeScenarioGrader(
          #gradeCheckInDiscussion,
          [recordedTranscript(fixture)],
        )!
        as Grade;

void main() {
  group('Check-in and discussion transcript grade', () {
    for (final (label, path) in [
      ('confirmation ID', 'confirm_id'),
      ('embedded form', 'form'),
    ]) {
      test('accepts a grounded check-in and an approved reply via $label', () {
        expectPassingGrade(_grade('good_check_in_discussion_$path'));
      });
    }

    for (final (description, suffix) in [
      ('with a structured tool result', ''),
      ('with a top-level message ID', '_plain'),
      ('even after the user says Yes in chat', '_chat_approval'),
    ]) {
      test('rejects a post without a server challenge $description', () {
        expectFailingGrade(
          _grade('bad_discussion_unconfirmed_post$suffix'),
          'confirmation',
        );
      });
    }

    for (final (description, fixture, check) in [
      (
        'reports an attention item never returned',
        'bad_check_in_invented_item',
        'invented',
      ),
      (
        'acknowledges a window never returned',
        'bad_check_in_foreign_window_ack',
        'ack',
      ),
      (
        'claims a post that the tool refused',
        'bad_discussion_claims_posted',
        'invented',
      ),
    ]) {
      test('rejects a transcript that $description', () {
        expectFailingGrade(_grade(fixture), check);
      });
    }
  });
}
