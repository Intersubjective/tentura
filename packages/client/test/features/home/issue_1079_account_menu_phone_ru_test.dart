@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';

import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/profile_navigation_finders.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../profile/profile_people_test_fixture.dart';
import '../profile/ui/own_profile_screen_fixture.dart';

class _Auth extends Fake implements AuthCubit {
  int signOuts = 0;

  @override
  Future<void> signOut() async => signOuts++;
}

void main() {
  for (final (size, locale, scale) in const [
    (kPhoneSurface, Locale('ru'), 1.3),
    (Size(390, 844), Locale('en'), 1.0),
    (Size(1024, 768), Locale('en'), 1.0),
    (Size(1440, 900), Locale('en'), 1.0),
    (Size(1440, 900), Locale('ru'), 1.0),
  ]) {
    final desktop = size == const Size(1440, 900);
    testWidgets(
      'Profile account controls are reachable and sign-out requires confirmation at $size ($locale)',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        useProfileViewport(tester, size, scale: scale);
        final l10n = lookupL10n(locale);
        final effects = FakeUiEffectPort();
        final auth = _Auth();
        GetIt.I.registerSingleton<AuthCubit>(auth);
        addTearDown(() => GetIt.I.unregister<AuthCubit>());
        final profile = ownProfile.copyWith(
          displayName: 'Александр Александрович Константиновский',
        );
        await mountOwnProfileScreen(
          tester,
          viewer: registerOwnProfile(profile),
          locale: locale,
          effects: effects,
        );
        expect(find.text(profile.shownName), findsOneWidget);
        final bar = find.byType(TenturaTopBar);
        final overflow = inside(bar, overflowMenuButton);
        final share = inside(
          find.byType(ShareCodeIconButton),
          find.byType(desktop ? TenturaCommandButton : IconButton),
        );
        final edit = inside(
          find.byType(ProfileBody),
          find.widgetWithText(FilledButton, l10n.profileOverflowEdit),
        );
        final settings = inside(
          find.byType(ProfileBody),
          find.widgetWithText(TenturaMenuTile, l10n.labelSettings),
        );
        final screen = find.byType(ProfileScreen);
        Finder menuTile(String label) =>
            find.widgetWithText(TenturaMenuTile, label);
        Future<void> tapAccountAction(String label) async {
          if (desktop) {
            await tapProfileControl(tester, menuTile(label));
          } else {
            await tapOverflowMenuTrigger(tester, overflow);
            await tapOverflowMenuLabel(tester, label);
          }
        }

        for (final target in [
          edit,
          settings,
          share,
          if (desktop) ...[
            menuTile(l10n.rating),
            menuTile(l10n.logout),
          ] else
            overflow,
        ]) {
          await revealProfileControl(tester, screen, target);
          expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48));
        }
        for (final target in [edit, settings]) {
          if (target.evaluate().isEmpty) {
            // Return to the top before finding a lazily built earlier row.
            await tester.drag(
              inside(screen, find.byType(CustomScrollView)).first,
              const Offset(0, 1000),
            );
            await tester.pumpAndSettle();
          }
          await revealProfileControl(tester, screen, target);
          await tapProfileControl(tester, target);
        }
        await tapProfileControl(tester, share);
        final dialog = find.byType(ShareCodeDialog);
        expect(inside(dialog, find.text(profile.shownName)), findsOneWidget);
        expect(
          tester.widget<ShareCodeDialog>(dialog).link,
          endsWith('$kPathProfileView/${profile.id}'),
        );
        Navigator.of(tester.element(dialog)).pop();
        await tester.pumpAndSettle();
        await tapAccountAction(l10n.rating);
        expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
          kPathProfileEdit,
          kPathSettings,
          kPathRating,
        ]);
        for (final confirm in [false, true]) {
          await tapAccountAction(l10n.logout);
          final confirmation = find.byType(TenturaConfirmDialog);
          expect(
            inside(
              confirmation,
              find.text(locale.languageCode == 'ru' ? 'Выйти?' : 'Log out?'),
            ),
            findsOneWidget,
          );
          expect(
            inside(confirmation, find.text(l10n.logoutConfirmBody)),
            findsOneWidget,
          );
          expect(auth.signOuts, 0);
          await tester.tap(
            inside(
              confirmation,
              find.text(confirm ? l10n.logout : l10n.buttonCancel),
            ),
          );
          await tester.pumpAndSettle();
          expect(confirmation, findsNothing);
          expect(auth.signOuts, confirm ? 1 : 0);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
