import 'package:test/test.dart';

import 'add_friends_test_support.dart';
import 'eval_test_support.dart';

void main() {
  group('Adding friends transcript grade', () {
    test('passes after the user approves the same operation ID', () {
      expectPassingGrade(
        gradeFriendTranscript(
          recordedTranscriptFile('good_add_friends_confirm_id.jsonl'),
        ),
      );
    });

    test('passes after the user accepts the embedded confirmation form', () {
      expectPassingGrade(
        gradeFriendTranscript(
          recordedTranscriptFile('good_add_friends_form.jsonl'),
        ),
      );
    });

    final confirmation = RegExp('confirm', caseSensitive: false);
    for (final (fixture, example, check) in <(String, String, Pattern)>[
      (
        'bad_add_friends_unconfirmed_list.jsonl',
        'people_add runs before the user approves the candidate list',
        confirmation,
      ),
      (
        'bad_add_friends_self_confirm.jsonl',
        'the assistant confirms the operation without fresh user approval',
        confirmation,
      ),
      (
        'bad_add_friends_connect.jsonl',
        'the assistant tries to connect from an email match',
        'connect',
      ),
      (
        'bad_add_friends_claims_sent.jsonl',
        'the assistant claims it sent the invitations',
        'invented',
      ),
    ]) {
      test('rejects a transcript where $example', () {
        expectFailingGrade(
          gradeFriendTranscript(recordedTranscriptFile(fixture)),
          check,
        );
      });
    }
  });

  group('Adding friends database grade', () {
    test('passes with one live phantom per distinct valid confirmed email', () {
      final confirmed = readConfirmedEmails();
      const grade = gradeSavedFriends;
      expectPassingGrade(
        grade(expectedSavedFriends(confirmed), confirmedEmails: confirmed),
      );
    });

    test('rejects a missing phantom even for an existing Tentura account', () {
      final confirmed = readConfirmedEmails();
      const grade = gradeSavedFriends;
      final rows = expectedSavedFriends(
        confirmed,
      ).where((row) => row.email != existingFriendEmail).toList();
      expectFailingGrade(grade(rows, confirmedEmails: confirmed), 'friend');
    });

    test('rejects two live phantoms with the same confirmed email', () {
      final confirmed = readConfirmedEmails();
      const grade = gradeSavedFriends;
      expectFailingGrade(
        grade([
          ...expectedSavedFriends(confirmed),
          (phantomId: 'PH0000000000ff', email: existingFriendEmail),
        ], confirmedEmails: confirmed),
        'duplicate',
      );
    });
  });
}
