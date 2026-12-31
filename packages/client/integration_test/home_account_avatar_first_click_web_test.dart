import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:get_it/get_it.dart';

import '../test/support/profile_navigation_finders.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the only account avatar opens Profile on the first click with browser semantics enabled',
    (tester) async {
      expect(kIsWeb, isTrue, reason: 'Run with flutter drive on Chrome');
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('profile-first-click'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
      final counts = <int>[];
      final names = <List<String>>[];
      for (final size in const [
        Size(375, 667),
        Size(1024, 768),
        Size(1440, 900),
        Size(667, 375),
      ]) {
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await goToPath(tester, kPathMyWork);
        await pumpSettleBounded(tester);
        final compact = size.width < 600;
        final nav = compact
            ? find.byType(HomeBottomNavigationBar)
            : find.byType(NavigationRail);
        final destination = profileDestination(tester, nav);
        expect(destination, findsOneWidget);
        await tester.ensureVisible(destination);
        await pumpSettleBounded(tester);
        final node = tester.getSemantics(destination);
        names.add(node.label.split('\n'));
        final browserNode = web.document.getElementById(
          'flt-semantic-node-${node.id}',
        );
        expect(browserNode?.getAttribute('role'), 'button');
        expect(find.byType(ProfileScreen), findsNothing);
        counts.add(find.byType(AccountNavBarAvatar).evaluate().length);
        await tapAndSettle(tester, destination.hitTestable());
        expect(currentAppUrl(), kPathProfile);
        expect(find.byType(ProfileScreen), findsOneWidget);
        expect(
          compact
              ? tester.widget<HomeBottomNavigationBar>(nav).selectedIndex
              : tester.widget<NavigationRail>(nav).selectedIndex,
          4,
        );
        expect(find.byType(MenuItemButton), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
      }
      expect(counts, [1, 1, 1, 1]);
      for (final name in names) {
        expect(name, hasLength(2));
        expect(name, contains('Profile'));
        expect(name, contains('Tab 5 of 5'));
      }
    },
  );
}
