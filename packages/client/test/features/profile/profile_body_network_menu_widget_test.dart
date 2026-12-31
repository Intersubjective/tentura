import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/home/ui/widget/how_tentura_works_content.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/orientation_rows.dart';
import '../../support/profile_screen_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

void main() {
  testWidgets('own profile network menu has no trust-graph entry (ru)', (
    tester,
  ) async {
    final screenCubit = ScreenCubit(FakeUiEffectPort());
    addTearDown(screenCubit.close);

    const profile = Profile(id: 'U1', displayName: 'Viewer');
    final l10n = await L10n.delegate.load(const Locale('ru'));
    await usePhoneSurface(tester);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: BlocProvider<ScreenCubit>.value(
          value: screenCubit,
          child: const Scaffold(
            body: CustomScrollView(
              slivers: [
                ProfileBody(
                  profile: profile,
                  part: ProfileBodyPart.menus,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Связи'), findsNothing);
    expect(find.text(l10n.showInviteGenealogy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Profile orientation closes and opens each current destination once',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      const profile = Profile(id: 'U1', displayName: 'Viewer');
      final viewer = LoadedOwnProfile(profile);
      addTearDown(viewer.close);
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        profileTestApp(
          viewer: viewer,
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                ProfileBody(profile: profile, profileCubit: viewer),
              ],
            ),
          ),
        ),
      );
      final reopen = find.widgetWithText(
        TenturaMenuTile,
        lookupL10n(const Locale('en')).orientationReopen,
      );
      final expected = <NavIntent>[];
      for (final (label, _, tab) in orientationDestinations) {
        await tester.ensureVisible(reopen);
        await tester.pumpAndSettle();
        await tester.tap(reopen.hitTestable());
        await tester.pumpAndSettle();
        expect(orientationContent, findsOneWidget);
        final row = orientationRow(label);
        expect(row, findsOneWidget);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row.hitTestable());
        await tester.pumpAndSettle();
        expect(orientationContent, findsNothing);
        expected.add(NavIntent('openHomeTab', {'tab': tab}));
        expect(navigator.intents, expected);
      }
    },
  );

  for (final (locale, people, invitations) in const [
    (Locale('en'), 'My People', 'Invitations'),
    (Locale('ru'), 'Мои люди', 'Приглашения'),
  ]) {
    testWidgets(
      'Profile management menu preserves its destinations and opens People and Invitations once ($locale)',
      (tester) async {
        const profile = Profile(id: 'U1', displayName: 'Viewer');
        final viewer = LoadedOwnProfile(profile);
        final effects = FakeUiEffectPort();
        final navigator = registerFakeAppNavigator();
        addTearDown(viewer.close);
        await tester.pumpWidget(
          profileTestApp(
            viewer: viewer,
            locale: locale,
            home: BlocProvider(
              create: (_) => ScreenCubit(effects),
              child: Scaffold(
                body: CustomScrollView(
                  slivers: [
                    ProfileBody(profile: profile, profileCubit: viewer),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = lookupL10n(locale);
        Finder tile(String label) =>
            find.widgetWithText(TenturaMenuTile, label);
        Future<void> tap(Finder target) async {
          expect(target, findsOneWidget);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        final edit = find.widgetWithText(
          FilledButton,
          l10n.profileOverflowEdit,
        );
        expect(edit, findsOneWidget);
        expect(
          find.ancestor(of: edit, matching: find.byType(TenturaMenuGroup)),
          findsNothing,
        );
        final paths = <String>[];
        for (final (target, path) in [
          (tile(l10n.showInviteGenealogy), kPathInviteGenealogy),
          (tile(l10n.showBeacons), '$kPathBeaconViewAll/${profile.id}'),
          (tile(l10n.myFactsTitle), kPathMyFacts),
          (tile(l10n.labelSettings), kPathSettings),
          (edit, kPathProfileEdit),
        ]) {
          await tap(target);
          paths.add(path);
          expect(
            effects.emitted.whereType<NavigatePush>().map((e) => e.path),
            paths,
          );
          expect(navigator.intents, isEmpty);
        }
        await tap(tile(l10n.orientationReopen));
        final how = find.byType(HowTenturaWorksContent);
        expect(
          inside(how, find.text(l10n.orientationIntroReopen)),
          findsOneWidget,
        );
        Navigator.of(tester.element(how)).pop();
        await tester.pumpAndSettle();
        expect(navigator.intents, isEmpty);
        expect(tester.takeException(), isNull);

        expect(find.byType(TenturaMenuGroup), findsNWidgets(2));
        expect(find.byType(TenturaMenuTile), findsNWidgets(7));
        for (final (title, items) in [
          (
            l10n.profileSectionNetwork,
            [
              people,
              invitations,
              l10n.showInviteGenealogy,
              l10n.showBeacons,
              l10n.myFactsTitle,
            ],
          ),
          (
            l10n.settingsSectionApp,
            [l10n.orientationReopen, l10n.labelSettings],
          ),
        ]) {
          final group = find.byWidgetPredicate(
            (widget) => widget is TenturaMenuGroup && widget.title == title,
          );
          expect(group, findsOneWidget);
          final rows = inside(group, find.byType(TenturaMenuTile));
          expect(rows, findsNWidgets(items.length));
          for (final item in items) {
            final row = inside(group, tile(item));
            expect(row, findsOneWidget);
            expect(
              tester.getSize(row).height,
              greaterThanOrEqualTo(kMinInteractiveDimension),
            );
          }
          if (title == l10n.profileSectionNetwork) {
            final labels = tester
                .widgetList<TenturaMenuTile>(rows)
                .map((w) => w.title)
                .toList();
            expect(labels.indexOf(invitations), labels.indexOf(people) + 1);
          }
        }

        final previousEffects = effects.emitted.toList();
        await tap(tile(people));
        expect(navigator.intents, [const NavIntent('openMyPeople')]);
        expect(effects.emitted, previousEffects);
        await tap(tile(invitations));
        expect(navigator.intents, [
          const NavIntent('openMyPeople'),
          const NavIntent('openInvitations'),
        ]);
        expect(effects.emitted, previousEffects);
      },
    );
  }
}
