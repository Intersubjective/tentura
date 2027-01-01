import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../../support/phone_surface.dart';
import '../../../support/popup_menu_geometry.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../support/typography_expectations.dart';
import 'own_profile_screen_fixture.dart';

final _availability = find.ancestor(
  of: find.byKey(const Key('availability_change_action')),
  matching: find.byType(TenturaTechCard),
);

Finder _menu(String title) => find.byWidgetPredicate(
  (widget) => widget is TenturaMenuGroup && widget.title == title,
  description: '$title menu card',
);

void main() {
  setUpAll(initializeDateFormatting);

  for (final (size, locale, scale, people, invitations) in const [
    (kPhoneSurface, Locale('ru'), 1.3, 'Мои люди', 'Приглашения'),
    (kPhoneSurface, Locale('en'), 1.0, 'My People', 'Invitations'),
    (Size(390, 844), Locale('en'), 1.0, 'My People', 'Invitations'),
    (Size(1440, 900), Locale('en'), 1.0, 'My People', 'Invitations'),
    (Size(1440, 900), Locale('ru'), 1.0, 'Мои люди', 'Приглашения'),
  ]) {
    testWidgets(
      'Profile management fits ${size.width.toInt()}×${size.height.toInt()} at $scale ($locale)',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        useProfileViewport(tester, size, scale: scale);
        await mountOwnProfileScreen(
          tester,
          viewer: registerOwnProfile(),
          locale: locale,
        );
        final expanded = size.width == 1440;
        expect(tester.takeException(), isNull);
        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(
          find.byType(SliverCrossAxisGroup),
          expanded ? findsOneWidget : findsNothing,
        );
        final network = _menu(lookupL10n(locale).profileSectionNetwork);
        if (expanded) {
          expect(
            tester.getTopLeft(network).dx,
            greaterThan(tester.getTopRight(_availability).dx),
          );
        }
        final bar = find.byType(TenturaTopBar);
        final l10n = lookupL10n(locale);
        if (expanded) {
          expect(bar, findsNothing);
          expect(overflowMenuButton, findsNothing);
          for (final label in [
            l10n.profileOverflowEdit,
            l10n.tooltipShareCode,
            l10n.personCreateEntry,
          ]) {
            expect(find.text(label).hitTestable(), findsOneWidget);
          }
          final settings = _menu(l10n.settingsSectionApp);
          expect(inside(network, find.text(l10n.rating)), findsOneWidget);
          expect(inside(network, find.text(l10n.logout)), findsNothing);
          expect(inside(settings, find.text(l10n.logout)), findsNothing);
          expect(
            tester
                .widget<TenturaMenuTile>(
                  find.widgetWithText(TenturaMenuTile, l10n.logout),
                )
                .destructive,
            isTrue,
          );
        } else {
          for (final action in [
            find.byTooltip(lookupL10n(locale).tooltipShareCode),
            overflowMenuButton,
            find.widgetWithIcon(IconButton, Icons.person_add),
          ]) {
            expect(inside(bar, action).hitTestable(), findsOneWidget);
          }
        }
        for (final label in [people, invitations]) {
          final tile = find.widgetWithText(TenturaMenuTile, label);
          expect(tile, findsOneWidget);
          expect(inside(network, tile), findsOneWidget);
          if (!expanded) {
            await tester.ensureVisible(tile);
            await tester.pumpAndSettle();
            expect(tile.hitTestable(), findsOneWidget);
          }
          final text = inside(tile, find.text(label));
          final paragraph = tester.renderObject<RenderParagraph>(text);
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          final tileRect = tester.getRect(tile);
          final textRect = tester.getRect(text);
          expect(textRect.left, greaterThanOrEqualTo(tileRect.left));
          expect(textRect.right, lessThanOrEqualTo(tileRect.right));
          expect(textRect.top, greaterThanOrEqualTo(tileRect.top));
          expect(textRect.bottom, lessThanOrEqualTo(tileRect.bottom));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in const [Size(320, 568), Size(390, 844), Size(1440, 900)]) {
    for (final dark in [false, true]) {
      testWidgets(
        'profile actions and cards fit ${size.width.toInt()}×${size.height.toInt()} in ${dark ? 'dark' : 'light'} mode',
        (
          tester,
        ) async {
          useProfileViewport(tester, size);
          await mountOwnProfileScreen(
            tester,
            viewer: registerOwnProfile(),
            dark: dark,
          );
          expect(tester.takeException(), isNull);
          expect(
            find.byType(TenturaMenuGroup),
            findsNWidgets(size.width == 1440 ? 3 : 2),
          );
          expect(
            inside(
              find.byType(TenturaTechCard),
              find.byKey(const Key('availability_change_action')),
            ),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(FilledButton, 'Edit profile'),
            findsOneWidget,
          );
          final l10n = lookupL10n(const Locale('en'));
          final availability = tester.getRect(_availability);
          final network = tester.getRect(_menu(l10n.profileSectionNetwork));
          final app = tester.getRect(_menu(l10n.settingsSectionApp));
          if (size.width < 600) {
            expect(availability.bottom, lessThanOrEqualTo(network.top));
            expect(network.bottom, lessThanOrEqualTo(app.top));
            expect(availability.left, closeTo(network.left, 1));
            expect(network.left, closeTo(app.left, 1));
          } else {
            final hero = tester.getRect(find.byType(ProfileIdentityHeader));
            // Measure actual content edges, not the width of the window.
            final cards = availability
                .expandToInclude(network)
                .expandToInclude(app);
            expect(hero.expandToInclude(cards).width, lessThanOrEqualTo(960));
            final inset = tester
                .element(_availability)
                .tt
                .cardPadding
                .horizontal;
            expect(hero.left, closeTo(cards.left, inset));
            expect(hero.right, closeTo(cards.right, inset));
            expect(hero.bottom, lessThanOrEqualTo(availability.top));
            expect(hero.bottom, lessThanOrEqualTo(network.top));
            expect(network.left, greaterThan(availability.right));
            expect(
              network.top,
              // The network section includes its top gap; the card does not.
              closeTo(
                availability.top - tester.element(_availability).tt.sectionGap,
                1,
              ),
            );
            expect(app.left, closeTo(network.left, 1));
          }
        },
      );
    }
  }

  for (final (width, scale) in [(1440.0, 1.5), (900.0, 1.0)]) {
    testWidgets(
      'own profile stacks availability before menus at $width px and $scale text scale',
      (tester) async {
        useProfileViewport(tester, Size(width, 900), scale: scale);
        await mountOwnProfileScreen(tester, viewer: registerOwnProfile());
        expect(tester.takeException(), isNull);
        final l10n = lookupL10n(const Locale('en'));
        final network = _menu(l10n.profileSectionNetwork);
        final app = _menu(l10n.settingsSectionApp);
        final availabilityRect = tester.getRect(_availability);
        final networkRect = tester.getRect(network);
        final appRect = tester.getRect(app);
        expect(availabilityRect.bottom, lessThanOrEqualTo(networkRect.top));
        expect(networkRect.bottom, lessThanOrEqualTo(appRect.top));
        expect(availabilityRect.left, closeTo(networkRect.left, 1));
        expect(networkRect.left, closeTo(appRect.left, 1));
        expect(find.byType(SliverCrossAxisGroup), findsNothing);
        expect(find.byType(CustomScrollView), findsOneWidget);

        // The same screen can split with sufficient room at normal text size.
        tester.view.physicalSize = const Size(1440, 900);
        tester.platformDispatcher.textScaleFactorTestValue = 1;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(SliverCrossAxisGroup), findsOneWidget);
        expect(
          tester.getTopLeft(network).dx,
          greaterThan(tester.getTopRight(_availability).dx),
        );
      },
    );
  }

  testWidgets('own profile refresh works on the shared desktop scroll', (
    tester,
  ) async {
    useProfileViewport(tester, const Size(1440, 900));
    final viewer = _RefreshCountingProfile();
    GetIt.I.registerSingleton<ProfileCubit>(viewer);
    addTearDown(() async {
      await GetIt.I.unregister<ProfileCubit>();
      await viewer.close();
    });
    await mountOwnProfileScreen(tester, viewer: viewer);
    final main = find.ancestor(
      of: _availability,
      matching: find.byType(CustomScrollView),
    );
    final scrollable = inside(main, find.byType(Scrollable));
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
    final initial = viewer.fetches;
    await tester.fling(main, const Offset(0, 320), 1000);
    await tester.pumpAndSettle();
    expect(viewer.fetches - initial, 1);
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(inside(main, find.byType(SliverCrossAxisGroup)), findsOneWidget);
  });

  testWidgets(
    'a long Russian name, empty bio and paused status fit a 375×667 phone at 130% text size',
    (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      useProfileViewport(tester, kPhoneSurface, scale: 1.3);
      final today = availabilityTodayUtc();
      final profile = ownProfile.copyWith(
        displayName: 'Александр Александрович Константиновский',
        availability: Availability(resumeOn: addUtcCalendarDays(today, 30)),
      );
      const ru = Locale('ru');
      await mountOwnProfileScreen(
        tester,
        viewer: registerOwnProfile(profile),
        locale: ru,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SliverCrossAxisGroup), findsNothing);
      expect(find.text(profile.shownName), findsOneWidget);
      expect(
        find.text(
          ownAvailabilityPrimaryLine(
            lookupL10n(ru),
            profile.availability,
            today,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Расскажите немного о себе'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Редактировать профиль'),
        findsOneWidget,
      );
    },
  );
}

class _RefreshCountingProfile extends LoadedOwnProfile {
  _RefreshCountingProfile() : super(ownProfile);

  int fetches = 0;

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {
    fetches++;
  }
}
