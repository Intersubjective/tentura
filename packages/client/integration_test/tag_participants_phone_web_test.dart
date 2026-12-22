// Run with --browser-dimension=375x810 for a 375x667 Chrome viewport.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/phone_surface.dart';
import '../test/support/tag_participants_phone_checks.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('touch scrolling and focus reach the Russian participant tag '
      'editor controls and the face pile announces every name', (tester) async {
    expect(
      tester.view.physicalSize / tester.view.devicePixelRatio,
      kPhoneSurface,
    );
    await checkTagParticipantsPhone(tester);
  });
}
