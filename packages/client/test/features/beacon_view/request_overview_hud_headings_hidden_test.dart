// Overview tab: drop the «Суть» section title and the HUD row labels for next
// step, helpers and reach; content and screen-reader labels stay.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import 'request_overview_fixtures.dart';

void main() {
  final l10nRu = lookupL10n(const Locale('ru'));

  testWidgets(
    'Overview omits the four HUD headings but keeps content and semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpOverview(
        tester,
        overviewHelperState(photos: 0).copyWith(isHelpOffered: true),
        locale: const Locale('ru'),
      );

      final hidden = [
        l10nRu.beaconHudEssenceLabel,
        l10nRu.beaconHudEditCurrentLineTitle,
        l10nRu.requestHelpersLabel,
        l10nRu.requestReachLabel,
      ];
      for (final heading in hidden) {
        expect(
          inOverviewBody(find.text(heading)),
          findsNothing,
          reason: '$heading is not shown in Overview',
        );
      }

      expect(overviewDescription, findsOneWidget);
      expect(
        inOverviewBody(find.text(kOverviewDescription)),
        findsOneWidget,
      );
      expect(
        inOverviewBody(find.text(l10nRu.requestStepNotSet)),
        findsOneWidget,
      );
      expect(
        inOverviewBody(find.text(l10nRu.beaconHudCounterHelpersShort(0))),
        findsOneWidget,
      );
      expect(
        inOverviewBody(find.byIcon(Icons.send_outlined)),
        findsOneWidget,
      );

      expect(
        find.bySemanticsLabel(l10nRu.beaconHudEssenceLabel),
        findsWidgets,
      );

      for (final spoken in [
        l10nRu.beaconHudEditCurrentLineTitle,
        l10nRu.requestHelpersLabel,
        l10nRu.requestReachLabel,
      ]) {
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(spoken))),
          findsWidgets,
          reason: '$spoken stays in semantics',
        );
      }

      semantics.dispose();
    },
  );
}