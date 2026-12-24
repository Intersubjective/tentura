// Run with BROWSER_DIMENSION=375x667@1 to pin the content viewport.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/constellation/fixtures/field_caption_screen.dart';
import '../test/features/constellation/fixtures/field_caption_zoom.dart';
import '../test/support/phone_surface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final input in [FieldZoom.wheel, FieldZoom.pinch]) {
    testWidgets(
      'phone browser keeps the same names after a ${input.name} round trip',
      (tester) async {
        expect(
          tester.view.physicalSize / tester.view.devicePixelRatio,
          kPhoneSurface,
        );
        await withCaptionScreen(
          tester,
          kPhoneSurface,
          captionContacts(5, placed: true),
          (cubit) async {
            final first = captionKeys(tester);
            expect(first.length, greaterThan(1));
            await zoomRoundTrip(tester, cubit, input: input);
            expect(
              captionKeys(tester),
              first,
              reason:
                  'Missing phone captions after ${input.name} returned to the fitted camera',
            );
          },
        );
      },
    );
  }
}
