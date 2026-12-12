import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart';
import 'eval_test_support.dart';

const _check = 'saved contacts for the fixture owner';
const _owner = 'U0123456789ab';
const _otherOwnerRow = (ownerId: 'U9876543210ab', name: 'Taylor');
const _contactRow = (ownerId: _owner, name: 'Morgan');

void main() {
  test(
    'the DB state grader passes when the expected owner has a contact',
    () {
      expectPassingGrade(
        gradeContactCount(
          [_otherOwnerRow, _contactRow],
          checkName: _check,
          ownerId: _owner,
          expectedCount: 1,
        ),
      );
    },
  );

  test(
    'the DB state grader names the check when the contact is missing',
    () {
      expectFailingGrade(
        gradeContactCount(
          [_otherOwnerRow],
          checkName: _check,
          ownerId: _owner,
          expectedCount: 1,
        ),
        _check,
      );
    },
  );
}
