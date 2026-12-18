import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/profile_screen_harness.dart';
import 'own_profile_screen_fixture.dart';

void main() {
  testWidgets(
    'a pending joiner review adds one actionable card only while available',
    (
      tester,
    ) async {
      final viewer = registerOwnProfile();
      final entry = find.byKey(const ValueKey('pending-joiner-review-entry'));
      final cards = find.byType(TenturaTechCard);
      final label = lookupL10n(const Locale('en')).joinerReviewOpen;

      await mountOwnProfileScreen(tester, viewer: viewer);
      expect(entry, findsNothing);
      expect(find.text(label), findsNothing);
      final cardCountWithoutReview = cards.evaluate().length;

      var opened = 0;
      await mountOwnProfileScreen(
        tester,
        viewer: viewer,
        openReview: () => opened++,
      );
      expect(entry, findsOneWidget);
      expect(inside(entry, find.text(label)), findsOneWidget);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.ancestor(of: entry, matching: cards), findsOneWidget);
      expect(cards, findsNWidgets(cardCountWithoutReview + 1));

      await mountOwnProfileScreen(tester, viewer: viewer);
      expect(entry, findsNothing);
      expect(cards, findsNWidgets(cardCountWithoutReview));
    },
  );
}
