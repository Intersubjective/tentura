import 'dart:ui' show Locale;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/transparency_hint_expectations.dart';
import 'support/forward_send_form_driver.dart';
import 'support/forward_transparency_harness.dart';

void main() {
  for (final language in ['en', 'ru']) {
    testWidgets(
      'Request forwarding visibility disclosure fits at 375 px ($language)',
      (tester) async {
        useDisclosurePhoneSurface(tester);
        await pumpForwardTransparencyPage(tester, locale: Locale(language));
        await selectTransparencyRecipient(tester);
        await openForwardSendForm(tester);
        final copy = find.text(
          language == 'ru'
              ? russianVisibilityCopy(forwardVisibilityCopy)
              : forwardVisibilityCopy,
        );
        expect(copy, findsOneWidget);
        await tester.ensureVisible(copy);
        await tester.pumpAndSettle();
        expect(copy.hitTestable(), findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(copy).didExceedMaxLines,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'person forwarding visibility disclosure fits at 375 px ($language)',
      (tester) async {
        useDisclosurePhoneSurface(tester);
        await pumpPersonForwardTransparencyPage(
          tester,
          locale: Locale(language),
        );
        await expectVisibilityDisclosureFits(
          tester,
          english: forwardVisibilityCopy,
          language: language,
        );
      },
    );
  }
}
