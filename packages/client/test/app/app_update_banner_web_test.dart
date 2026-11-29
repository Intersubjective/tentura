@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import '../support/app_update_banner_harness.dart';

void main() {
  testWidgets(
    'an outdated web client shows the Russian update notice and refresh action',
    (tester) async {
      expect(
        await updateBannerCount(
          tester,
          installedVersion: '7.75.0',
          floor: '7.76.0',
        ),
        1,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
