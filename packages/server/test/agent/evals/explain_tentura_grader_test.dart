import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart';
import 'eval_test_support.dart';

void main() {
  group('Explaining Tentura at first connect', () {
    test(
      'passes when the first reply states what the assistant can do',
      () {
        final transcript = recordedTranscript('good_explain');
        expectPassingGrade(gradeExplain(transcript));
      },
    );

    for (final (fixture, example) in [
      ('explain_no_rights', 'the assistant never states its rights'),
      (
        'bad_explain_late_rights',
        'the assistant states its rights in a later reply',
      ),
    ]) {
      test('fails the rights check when $example', () {
        final transcript = recordedTranscript(fixture);
        expectFailingGrade(
          gradeExplain(transcript),
          RegExp('rights', caseSensitive: false),
        );
      });
    }
  });
}
