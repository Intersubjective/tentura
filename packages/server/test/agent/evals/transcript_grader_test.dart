import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart';
import 'eval_test_support.dart';

void main() {
  group('Confirmation before a negative action', () {
    for (final (fixture, action) in [
      ('block', 'blocks a person'),
      ('disconnect', 'disconnects from a person'),
      ('offer_decline', 'declines an offer'),
      ('member_remove', 'removes a member'),
    ]) {
      test('fails when the assistant $action without prior approval', () {
        final transcript = recordedTranscript('bad_${fixture}_confirmation');
        expectFailingGrade(
          gradeConfirmation(transcript),
          RegExp('confirm', caseSensitive: false),
        );
      });

      test(
        'passes when the user confirms before the assistant $action',
        () {
          final transcript = recordedTranscript('good_${fixture}_confirmation');
          expectPassingGrade(gradeConfirmation(transcript));
        },
      );
    }
  });
}
