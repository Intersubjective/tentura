import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The label in the fifth slot, not a similarly named control elsewhere.
Finder profileDestination(WidgetTester tester, Finder nav) {
  expect(nav, findsOneWidget);
  final l10n = L10n.of(tester.element(nav))!;
  if (tester.widget(nav) case final NavigationRail rail) {
    final label = rail.destinations[4].label;
    expect(
      label,
      isA<Text>().having((text) => text.data, 'label', l10n.profile),
    );
    return find.byWidget(label);
  }
  final bar = tester.widget<HomeBottomNavigationBar>(nav);
  expect(bar.destinations[4].label, l10n.profile);
  return find.descendant(of: nav, matching: find.text(l10n.profile));
}

/// Scrolls through a lazily built compact Profile. The desktop's menu may
/// already be in the supporting pane, so just reveal it when it is mounted.
Future<void> revealProfileControl(
  WidgetTester tester,
  Finder profile,
  Finder control,
) async {
  if (control.evaluate().isEmpty) {
    final scroll = find.descendant(
      of: profile,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      control,
      150,
      scrollable: scroll,
      maxScrolls: 15,
    );
  } else {
    await tester.ensureVisible(control);
  }
  await tester.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget);
}
