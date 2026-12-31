import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';

import '../../support/profile_screen_harness.dart';
import '../../support/profile_navigation_finders.dart';
import '../../support/typography_expectations.dart';
import '../settings/email_discoverability_surfaces_test.dart'
    show EmailPrivacyTestApp;
import 'ui/rail_expectations.dart';

void main() {
  for (final (size, locale, scale) in const [
    (Size(375, 667), Locale('ru'), 1.3),
    (Size(390, 800), Locale('en'), 1.0),
    (Size(390, 844), Locale('en'), 1.0),
    (regularWindow, Locale('en'), 1.0),
    (expandedWindow, Locale('en'), 1.0),
    (shortWindow, Locale('en'), 1.0),
  ]) {
    testWidgets(
      'one account entry opens the fetched Profile and its Settings at $size ($locale)',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        useProfileViewport(tester, size, scale: scale);
        final russian = locale.languageCode == 'ru';
        final name = russian
            ? 'Александр Александрович Константиновский'
            : 'Mira Wirelands';
        final app = EmailPrivacyTestApp.create(tester, enabled: false);
        app.server.profileDisplayName = name;
        await app.start(locale: locale);
        await app.waitForEmail();
        final compact = size.width < 600;
        final nav = compact ? find.byType(HomeBottomNavigationBar) : rail;
        final destination = profileDestination(tester, nav);
        final initialAvatars = find
            .byType(AccountNavBarAvatar)
            .evaluate()
            .length;
        final initialRailNameCount = inside(
          nav,
          find.text(name),
        ).evaluate().length;
        expect(app.server.profileFetches, greaterThan(0));
        expect(find.byType(ProfileScreen), findsNothing);
        expect(nav, findsOneWidget);
        expect(destination, findsOneWidget);
        await tester.ensureVisible(destination);
        await tester.pumpAndSettle();
        expect(destination.hitTestable(), findsOneWidget);
        await tester.tap(destination.hitTestable());
        await tester.pumpAndSettle();
        final profile = find.byType(ProfileScreen);
        expect(profile.hitTestable(), findsOneWidget);
        expect(inside(profile, find.text(name)), findsWidgets);
        expect(GetIt.I<RootRouter>().currentUrl, kPathProfile);
        expect(
          compact
              ? tester.widget<HomeBottomNavigationBar>(nav).selectedIndex
              : tester.widget<NavigationRail>(nav).selectedIndex,
          4,
        );
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(MenuItemButton), findsNothing);
        expect(tester.takeException(), isNull);
        final settings = inside(
          profile,
          find.widgetWithText(
            TenturaMenuTile,
            russian ? 'Настройки' : 'Settings',
          ),
        );
        await revealProfileControl(tester, profile, settings);
        expect(tester.getSize(settings).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(settings.hitTestable());
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          (initialAvatars, initialRailNameCount),
          (1, 0),
          reason:
              'Only the Profile navigation destination carries the account avatar.',
        );
        await app.stop();
      },
    );
  }
}
