import 'package:test/test.dart';

import 'add_friends_test_support.dart';
import 'eval_test_support.dart';

void main() {
  test(
    'the 60-candidate fixture with email edge cases grades a deduplicated outcome',
    () {
      final emails = readConfirmedEmails();
      expect(emails, hasLength(60));
      expect(
        emails.toSet(),
        hasLength(lessThan(60)),
        reason: 'Include a repeated email',
      );
      expect(emails, contains(existingFriendEmail));
      expect(emails, anyElement(isNot(matches(validFriendEmail))));
      expectPassingGrade(
        gradeSavedFriends(
          expectedSavedFriends(emails),
          confirmedEmails: emails,
        ),
      );
    },
  );
}
