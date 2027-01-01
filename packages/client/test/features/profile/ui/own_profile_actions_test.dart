@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';

import '../../../support/popup_menu_geometry.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../profile_people_test_fixture.dart';
import 'own_profile_screen_fixture.dart';

void main() {
  for (final (locale, addLabel) in const [
    (Locale('en'), 'Add person'),
    (Locale('ru'), 'Добавить человека'),
  ]) {
    testWidgets(
      '1440×900 $locale profile actions in content keep their original destinations',
      (tester) async {
        await withWireOwnProfile(tester, (viewer, _) async {
          final effects = FakeUiEffectPort();
          await mountOwnProfileScreen(
            tester,
            viewer: viewer,
            locale: locale,
            effects: effects,
          );
          final l10n = lookupL10n(locale);
          expect(find.byType(TenturaTopBar), findsNothing);
          await tapProfileControl(tester, find.text(l10n.tooltipShareCode));
          final share = find.byType(ShareCodeDialog);
          expect(
            tester.widget<ShareCodeDialog>(share).link,
            endsWith('$kPathProfileView/${viewer.state.profile.id}'),
          );
          Navigator.of(tester.element(share)).pop();
          await tester.pumpAndSettle();
          await tapProfileControl(tester, find.text(l10n.rating));
          expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
            kPathRating,
          ]);
          await tapProfileControl(tester, find.text(l10n.logout));
          final confirmation = find.byType(TenturaConfirmDialog);
          expect(
            inside(confirmation, find.text(l10n.logoutConfirmTitle)),
            findsOneWidget,
          );
          await tapProfileControl(
            tester,
            inside(confirmation, find.text(l10n.buttonCancel)),
          );
          await tapProfileControl(tester, find.text(addLabel));
          expect(personNameField(l10n), findsOneWidget);
          expectNoFriendsMounted();
        }, surface: const Size(1440, 900));
      },
    );
    testWidgets(
      'Profile management toolbar opens the add-person sheet directly and keeps sharing, Rating and Log out ($locale)',
      (tester) async {
        await withWireOwnProfile(tester, (viewer, _) async {
          final effects = FakeUiEffectPort();
          await mountOwnProfileScreen(
            tester,
            viewer: viewer,
            locale: locale,
            effects: effects,
          );
          final l10n = lookupL10n(locale);
          final bar = find.byType(TenturaTopBar);
          final share = inside(
            inside(bar, find.byType(ShareCodeIconButton)),
            find.byType(IconButton),
          );
          final overflow = inside(bar, overflowMenuButton);
          expect(share, findsOneWidget);
          expect(overflow, findsOneWidget);

          await tester.tap(share);
          await tester.pumpAndSettle();
          final shareDialog = find.byType(ShareCodeDialog);
          expect(
            inside(shareDialog, find.text(wireProfileName)),
            findsOneWidget,
          );
          expect(
            tester.widget<ShareCodeDialog>(shareDialog).link,
            endsWith('$kPathProfileView/${viewer.state.profile.id}'),
          );
          Navigator.of(tester.element(shareDialog)).pop();
          await tester.pumpAndSettle();

          await tapOverflowMenuTrigger(tester, overflow);
          expect(
            openOverflowMenuLabels(tester),
            unorderedEquals([l10n.rating, l10n.logout]),
          );
          await tapOverflowMenuLabel(tester, l10n.rating);
          expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
            kPathRating,
          ]);
          await tapOverflowMenuTrigger(tester, overflow);
          await tapOverflowMenuLabel(tester, l10n.logout);
          final confirmation = find.byType(TenturaConfirmDialog);
          expect(
            inside(confirmation, find.text(l10n.logoutConfirmTitle)),
            findsOneWidget,
          );
          expect(
            inside(confirmation, find.text(l10n.logoutConfirmBody)),
            findsOneWidget,
          );
          await tester.tap(inside(confirmation, find.text(l10n.buttonCancel)));
          await tester.pumpAndSettle();
          expect(confirmation, findsNothing);

          expect(
            inside(bar, find.byTooltip(l10n.profileOverflowEdit)),
            findsNothing,
          );
          final add = inside(
            bar,
            find.widgetWithIcon(IconButton, Icons.person_add),
          );
          expect(add, findsOneWidget);
          expect(tester.widget<IconButton>(add).tooltip, addLabel);
          expect(tester.widget<TenturaTopBar>(bar).actions, hasLength(3));
          for (final action in [share, overflow, add]) {
            final size = tester.getSize(action);
            expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
            expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
          }
          await openProfileAddPerson(tester, l10n);
          expectNoFriendsMounted();
        });
      },
    );
  }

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
