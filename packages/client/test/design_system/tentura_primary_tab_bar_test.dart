import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/count_badge_expectations.dart';

const _tabs = [Tab(text: 'Trusted'), Tab(text: 'Invitations')];

void main() {
  testWidgets('only a counted tab gets a neutral badge after its label', (
    tester,
  ) async {
    Future<void> pumpTabs(List<int?>? counts) => tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: DefaultTabController(
          length: 2,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: TenturaPrimaryTabBar(tabs: _tabs, counts: counts),
            ),
          ),
        ),
      ),
    );

    final strip = find.byType(TenturaPrimaryTabBar);
    Finder labelInStrip(String text) =>
        find.descendant(of: strip, matching: find.text(text));
    Finder tabFor(Finder label) =>
        find.ancestor(of: label, matching: find.byType(Tab));
    final trusted = tabFor(labelInStrip('Trusted'));
    final invitationsLabel = labelInStrip('Invitations');
    final invitations = tabFor(invitationsLabel);
    final badges = find.byType(TenturaCountBadge);
    await pumpTabs(null);
    expect(trusted, findsOneWidget);
    expect(invitations, findsOneWidget);
    expect(badges, findsNothing);

    await pumpTabs([null, 4]);
    expect(trusted, findsOneWidget);
    expect(invitations, findsOneWidget);
    expect(badges, findsOneWidget);
    final tt = tester.element(invitations).tt;
    final badge = find.descendant(of: invitations, matching: badges);
    expectCountBadge(
      tester,
      badge: badge,
      count: '4',
      background: tt.neutralCounter,
      foreground: tt.onNeutralCounter,
    );
    expect(
      tester.getRect(badge).left,
      greaterThanOrEqualTo(tester.getRect(invitationsLabel).right),
    );
  });
}
