import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'support/recipient_phone_layout_checks.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  for (final size in [
    kNarrowPhoneSurface,
    kPhoneSurface,
    const Size(667, 375),
  ]) {
    final window = '${size.width.toInt()}×${size.height.toInt()} RU';
    for (final isPost in [false, true]) {
      final publication = isPost ? 'Post' : 'Request';
      testWidgets('$window: Forward $publication keeps recipients readable, '
          'reachable and in place through selection and filtering', (
        tester,
      ) async {
        final wire = recipientPhoneWire()..servesPost = isPost;
        await wire.run(
          tester,
          size: size,
          () => checkTaggedPhoneRecipientJourney(
            tester,
            measureName: size.width < size.height,
            selected: () => wire.cubit.state.selectedIds,
          ),
        );
      });
    }
  }
}
