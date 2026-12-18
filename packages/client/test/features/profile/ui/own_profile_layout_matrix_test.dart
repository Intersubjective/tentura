import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../../support/phone_surface.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../support/typography_expectations.dart';
import 'own_profile_screen_fixture.dart';

void main() {
  setUpAll(initializeDateFormatting);

  for (final size in const [Size(390, 844), Size(1440, 900)]) {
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
          expect(find.byType(TenturaMenuGroup), findsNWidgets(2));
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
        },
      );
    }
  }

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
