// Run with BROWSER_DIMENSION=375x667@1 to pin the content viewport.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/constellation/fixtures/imported_tag_field.dart';
import '../test/support/phone_surface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final people in TaggedPeople.values) {
    for (final readingScale in [false, true]) {
      testWidgets(
        'phone browser ${readingScale ? "shows the tag pill at" : "hides the tag pill below"} reading scale for ${people.name} people on load, after a pinch out and back and after a tab return',
        (tester) async {
          expect(
            tester.view.physicalSize / tester.view.devicePixelRatio,
            kPhoneSurface,
          );
          await checkPhonePill(tester, people, readingScale: readingScale);
        },
      );
    }
  }
}
