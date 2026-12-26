import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';

import '../../../support/popup_menu_geometry.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import 'own_profile_screen_fixture.dart';

void main() {
  testWidgets(
    'the profile toolbar offers only QR sharing and the Rating and Log out menu',
    (
      tester,
    ) async {
      await mountOwnProfileScreen(tester, viewer: registerOwnProfile());
      final l10n = lookupL10n(const Locale('en'));
      final bar = find.byType(TenturaTopBar);
      final share = inside(bar, find.byType(ShareCodeIconButton));
      final overflow = inside(bar, overflowMenuButton);
      expect(share, findsOneWidget);
      expect(overflow, findsOneWidget);

      await tester.tap(overflow);
      await tester.pumpAndSettle();
      expect(find.text(l10n.rating), findsOneWidget);
      expect(find.text(l10n.logout), findsOneWidget);
      await tester.tapAt(const Offset(20, 200));
      await tester.pumpAndSettle();

      final sizes = [
        tester.getSize(inside(share, find.byType(IconButton))),
        tester.getSize(overflow),
      ];
      expect(
        inside(bar, find.byTooltip(l10n.profileOverflowEdit)),
        findsNothing,
      );
      expect(tester.widget<TenturaTopBar>(bar).actions, hasLength(2));
      for (final size in sizes) {
        expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      }
    },
  );

  for (final (locale, label) in const [
    (Locale('en'), 'Edit profile'),
    (Locale('ru'), 'Редактировать профиль'),
  ]) {
    testWidgets(
      'the tonal body action opens the profile editor once ($locale)',
      (
        tester,
      ) async {
        final effects = FakeUiEffectPort();
        await mountOwnProfileScreen(
          tester,
          viewer: registerOwnProfile(),
          locale: locale,
          effects: effects,
        );
        expect(lookupL10n(locale).profileOverflowEdit, label);
        final edit = inside(
          find.byType(ProfileBody),
          find.widgetWithText(FilledButton, label),
        );
        expect(edit, findsOneWidget);
        final surface = inside(
          edit,
          find.byWidgetPredicate(
            (widget) =>
                widget is Material && widget.type == MaterialType.button,
          ),
        );
        expect(surface, findsOneWidget);
        expect(
          tester.widget<Material>(surface).color,
          Theme.of(tester.element(edit)).colorScheme.secondaryContainer,
          reason: 'Edit profile uses the Material 3 tonal button surface.',
        );
        expect(effects.emitted, isEmpty);
        await tester.tap(edit);
        await tester.pumpAndSettle();
        expect(
          effects.emitted,
          [
            isA<NavigatePush>().having(
              (effect) => effect.path,
              'path',
              kPathProfileEdit,
            ),
          ],
        );
      },
    );
  }
}
