import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../home/ui/rail_expectations.dart';
import 'requests_title_test_support.dart';

void main() {
  setUpRequestsTitleTests();

  // The sizes QA saw two buttons at; 1024 is already `expanded`, which never
  // had the duplicate.
  for (final size in const [Size(768, 1024), Size(667, 375)]) {
    testWidgets(
      '$size shows only the rail create control, not a duplicate in the bar (#1590)',
      (tester) async {
        final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
        await mountRequests(
          tester,
          desk,
          size: size,
          wrap: (child) => HomeRailFrame(
            selectedTab: HomeTab.work,
            child: child,
          ),
        );
        final l10n = L10n.of(tester.element(find.byType(HomeRailFrame)))!;
        expect(find.byTooltip(l10n.newBeacon), findsOneWidget);
        expect(railFab, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'compact width keeps a single create control in the top bar (#1590)',
    (tester) async {
      final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
      await mountRequests(tester, desk);
      final l10n = L10n.of(tester.element(requestsPageTitle))!;
      expect(find.byTooltip(l10n.newBeacon), findsOneWidget);
      expect(rail, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
