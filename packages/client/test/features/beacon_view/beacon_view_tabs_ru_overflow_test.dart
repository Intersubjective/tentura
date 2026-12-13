import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/count_badge_expectations.dart';
import '../../support/typography_expectations.dart';
import 'beacon_view_screen_harness.dart';
import 'help_offer_author_seen_test_support.dart' show kOfferer;

void main() {
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'large Russian phone text and the People badge fit while scrolling',
    (
      tester,
    ) async {
      const size = Size(375, 667);
      const locale = Locale('ru');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await pumpBeaconViewHarness(
        tester,
        size: size,
        locale: locale,
        textScaler: const TextScaler.linear(1.3),
        plan: kBeaconViewHarnessOneStepPlan,
        beaconState: beaconViewHarnessAuthorState().copyWith(
          helpOffers: [
            TimelineHelpOffer(
              user: kOfferer,
              message: 'Могу помочь',
              createdAt: kBeaconViewHarnessNow,
              updatedAt: kBeaconViewHarnessNow,
            ),
          ],
        ),
        threadsState: beaconViewHarnessThreadsState(),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(BeaconNowSurface), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final peopleTab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
      final badge = find.descendant(
        of: peopleTab,
        matching: countBadgeWithLabel('1'),
      );
      final tokens = tester.element(peopleTab).tt;
      expectCountBadge(
        tester,
        badge: badge,
        count: '1',
        background: tokens.attentionCounter,
        foreground: tokens.onAttentionCounter,
      );
      final l10n = lookupL10n(locale);
      final tabs = {
        TestIds.beaconTabNow: l10n.labelBeaconTabNow,
        TestIds.beaconTabPlan: l10n.labelBeaconTabPlan,
        TestIds.beaconTabRoom: l10n.labelBeaconTabChat,
        TestIds.beaconTabPeople: l10n.labelBeaconTabPeople,
      };
      for (final entry in tabs.entries) {
        final tab = find.byKey(TestIds.key(entry.key));
        expect(
          find.descendant(of: tab, matching: find.text(entry.value)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tab, matching: find.byType(Icon)),
          findsNothing,
        );
      }
    },
  );
}
