import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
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
    'the profile hub keeps Settings in App and opens the editor from a separate action',
    (
      tester,
    ) async {
      const profile = Profile(id: 'U1', displayName: 'Viewer');
      final viewer = LoadedOwnProfile(profile);
      final effects = FakeUiEffectPort();
      addTearDown(viewer.close);
      await tester.pumpWidget(
        profileTestApp(
          viewer: viewer,
          home: BlocProvider(
            create: (_) => ScreenCubit(effects),
            child: Scaffold(
              body: CustomScrollView(
                slivers: [ProfileBody(profile: profile, profileCubit: viewer)],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = lookupL10n(const Locale('en'));
      expect(find.byType(TenturaMenuGroup), findsNWidgets(2));
      expect(find.byType(TenturaMenuTile), findsNWidgets(5));
      for (final (title, items) in [
        (
          l10n.profileSectionNetwork,
          [l10n.showInviteGenealogy, l10n.showBeacons, l10n.myFactsTitle],
        ),
        (l10n.settingsSectionApp, [l10n.orientationReopen, l10n.labelSettings]),
      ]) {
        final group = find.byWidgetPredicate(
          (widget) => widget is TenturaMenuGroup && widget.title == title,
        );
        expect(group, findsOneWidget);
        for (final item in items) {
          final tile = inside(
            group,
            find.widgetWithText(TenturaMenuTile, item),
          );
          expect(tile, findsOneWidget);
          expect(
            tester.getSize(tile).height,
            greaterThanOrEqualTo(kMinInteractiveDimension),
          );
        }
      }

      final settings = find.widgetWithText(TenturaMenuTile, l10n.labelSettings);
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
        kPathSettings,
      ]);

      final edit = find.widgetWithText(FilledButton, l10n.profileOverflowEdit);
      expect(edit, findsOneWidget);
      expect(
        find.ancestor(of: edit, matching: find.byType(TenturaMenuGroup)),
        findsNothing,
      );
      await tester.ensureVisible(edit);
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
        kPathSettings,
        kPathProfileEdit,
      ]);
    },
  );
}
