import 'package:flutter_test/flutter_test.dart';

import '../../support/privacy/privacy_choices_contract.dart';
import '../../support/privacy/push_choice_storage_native.dart';

void main() {
  test(
    'Maps and push default off and both opt-ins survive recreating the repository',
    () async {
      final open = newPushChoiceStorage();
      final first = open();
      expect(
        await Future.wait([readMapsChoice(first), readPushChoice(first)]),
        [false, false],
      );

      await enablePrivacyChoices(first);
      final reopened = open();
      expect(reopened, isNot(same(first)));
      expect(
        await Future.wait([readMapsChoice(reopened), readPushChoice(reopened)]),
        [true, true],
      );
    },
  );
}
