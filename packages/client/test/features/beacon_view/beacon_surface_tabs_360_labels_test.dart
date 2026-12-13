// #609: on a 360 dp phone the Request tab bar keeps all four words, in
// English and in Russian, measured with the bundled app font rather than the
// test font, whose 1 em glyphs are far wider than any real label.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'beacon_view_screen_harness.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('Russian phone tabs keep text and never fall back to icons', (
    tester,
  ) async {
    const locale = Locale('ru');
    await pumpBeaconViewHarness(
      tester,
      plan: kBeaconViewHarnessOneStepPlan,
      size: const Size(360, 800),
      textScaler: const TextScaler.linear(1.3),
      beaconState: beaconViewHarnessAuthorState(),
      threadsState: beaconViewHarnessThreadsState(),
      locale: locale,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = lookupL10n(locale);
    final labels = {
      TestIds.beaconTabNow: l10n.labelBeaconTabNow,
      TestIds.beaconTabPlan: l10n.labelBeaconTabPlan,
      TestIds.beaconTabRoom: l10n.labelBeaconTabChat,
      TestIds.beaconTabPeople: l10n.labelBeaconTabPeople,
    };
    for (final entry in labels.entries) {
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
  });

  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets('360 dp, ${locale.languageCode}: all four tab labels show', (
      tester,
    ) async {
      await pumpBeaconViewHarness(
        tester,
        plan: kBeaconViewHarnessOneStepPlan,
        size: const Size(360, 800),
        beaconState: beaconViewHarnessAuthorState(),
        threadsState: beaconViewHarnessThreadsState(),
        locale: locale,
      );
      await tester.pumpAndSettle();

      final l10n = lookupL10n(locale);
      final tabs = find.byType(BeaconSurfaceTabs);
      expect(tabs, findsOneWidget);
      for (final label in [
        l10n.labelBeaconTabNow,
        l10n.labelBeaconTabPlan,
        l10n.labelBeaconTabChat,
        l10n.labelBeaconTabPeople,
      ]) {
        final text = find.descendant(of: tabs, matching: find.text(label));
        expect(text, findsOneWidget, reason: '$label is hidden');
        expect(
          tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
          isFalse,
          reason: '$label is cut',
        );
      }
    });
  }
}
