import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'requests_title_test_support.dart';

void main() {
  setUpRequestsTitleTests();

  for (final locale in [const Locale('ru'), const Locale('en')]) {
    testWidgets(
      'issue 1693: ${locale.languageCode} Requests title is legible at 320×568',
      (tester) async {
        await useNarrowPhoneSurface(tester);
        final l10n = lookupL10n(locale);
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests()),
          size: kNarrowPhoneSurface,
          locale: locale,
        );
        final title = l10n.myWork;
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('${title.characters.first}…'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
