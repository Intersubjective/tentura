import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/popup_menu_geometry.dart';
import '../../support/profile_screen_harness.dart';
import '../profile/ui/own_profile_screen_fixture.dart';

void main() {
  for (final (size, locale, scale) in const [
    (Size(375, 667), Locale('ru'), 1.3),
    (Size(1024, 768), Locale('en'), 1.0),
    (Size(1440, 900), Locale('en'), 1.0),
    (Size(1440, 900), Locale('ru'), 1.0),
  ]) {
    final desktop = size == const Size(1440, 900);
    testWidgets(
      'Profile account actions use one icon and one label keyline at $size ($locale)',
      (tester) async {
        useProfileViewport(tester, size, scale: scale);
        await mountOwnProfileScreen(
          tester,
          viewer: registerOwnProfile(),
          locale: locale,
        );
        final l10n = lookupL10n(locale);
        if (!desktop) {
          await tapOverflowMenuTrigger(tester, overflowMenuButton);
        }
        final icons = <double>[];
        final labels = <double>[];
        for (final (label, glyph) in [
          (l10n.rating, Icons.leaderboard),
          (l10n.logout, Icons.logout),
        ]) {
          final row = desktop
              ? find.widgetWithText(TenturaMenuTile, label)
              : overflowMenuRowFor(label);
          if (desktop) {
            await tester.ensureVisible(row);
            await tester.pumpAndSettle();
          }
          expect(row.hitTestable(), findsOneWidget);
          final icon = tester.getRect(inside(row, find.byIcon(glyph)));
          final text = tester.getRect(inside(row, find.text(label)));
          expect(icon.right, lessThan(text.left));
          final bounds = tester.getRect(row);
          expect(bounds.intersect(icon), icon);
          expect(bounds.intersect(text), text);
          icons.add(icon.left);
          labels.add(text.left);
        }
        expect(icons.first, closeTo(icons.last, 1));
        expect(labels.first, closeTo(labels.last, 1));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
