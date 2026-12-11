import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../../../support/fake_app_navigator.dart';
import '../rail_expectations.dart';

Future<void> _pump(
  WidgetTester tester, {
  Size size = expandedWindow,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: const TenturaResponsiveScope(
        child: HomeRailFrame(
          selectedTab: HomeTab.work,
          child: Scaffold(body: Text('Request detail')),
        ),
      ),
    ),
  );
}

void main() {
  for (final (size, extended) in [
    (regularWindow, false),
    (expandedWindow, true),
  ]) {
    testWidgets(
      'pushed route shows all rail labels at ${size.width.toInt()} pixels',
      (tester) async {
        await _pump(tester, size: size);
        expectRailWidth(tester, extended: extended);
      },
    );

    testWidgets(
      'pushed route has a styled New request FAB at ${size.width.toInt()} pixels',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        await _pump(tester, size: size);
        expectRailFab(tester);
        await tester.tap(inRail(find.bySemanticsLabel('New request')));
        await tester.pump();
        expect(navigator.intents, [const NavIntent('createBeacon')]);
      },
    );
  }

  testWidgets('pushed route emphasizes the selected Requests destination', (
    tester,
  ) async {
    await _pump(tester, size: regularWindow);
    expectRailSelection(tester);
  });

  for (final (mode, theme) in [
    ('light', TenturaTheme.light()),
    ('dark', TenturaTheme.dark()),
  ]) {
    for (final size in [regularWindow, expandedWindow]) {
      testWidgets(
        '$mode pushed route and its rail share the frame color at ${size.width.toInt()} pixels',
        (tester) async {
          await _pump(tester, size: size, theme: theme);
          expectRailAndPaneFrame(tester);
        },
      );
    }
  }

  testWidgets(
    'a short Russian pushed route can scroll to every rail control and open Me',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester, size: shortWindow, locale: const Locale('ru'));
      await revealShortRailControls(tester);
      await tester.tap(find.byKey(HomeRailAccountFooter.footerKey));
      await tester.pump();
      expect(navigator.intents, [
        const NavIntent('openHomeTab', {'tab': HomeTab.me}),
      ]);
    },
  );
}
