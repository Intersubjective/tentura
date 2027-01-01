import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../../support/profile_screen_harness.dart';
import '../../../support/fake_app_navigator.dart';
import 'rail_expectations.dart';

class RailStatusProfile extends LoadedOwnProfile {
  RailStatusProfile(this.today)
    : super(
        Profile(
          id: 'Uviewer000001',
          displayName: 'Ada Morrison',
          availability: Availability(resumeOn: addUtcCalendarDays(today, 30)),
        ),
      );

  final DateTime today;
  int resumes = 0;

  void setAvailability(Availability availability) => emit(
    state.copyWith(profile: state.profile.copyWith(availability: availability)),
  );

  @override
  Future<void> resumeAvailability() async {
    resumes++;
    setAvailability(Availability.open());
  }
}

void expectOneRailAccount() {
  expect(inRail(find.byType(AccountNavBarAvatar)), findsOneWidget);
  expect(inRail(find.text('Profile')), findsOneWidget);
  expect(inRail(find.text('Ada Morrison')), findsNothing);
  expect(inRail(find.byTooltip('Ada Morrison')), findsNothing);
}

Future<void> exerciseRailPausedStatus(
  WidgetTester tester,
  RailStatusProfile viewer,
  Size size,
  FakeAppNavigator navigator,
) async {
  expect(
    tester
        .widget<NavigationRail>(rail)
        .destinations
        .map((d) => (d.label as Text).data),
    ['Posts', 'Requests', 'Field', 'Activity', 'Profile'],
  );
  expectRailFab(tester);
  await tester.ensureVisible(railFab);
  await tester.pumpAndSettle();
  expect(railFab.hitTestable(), findsOneWidget);
  await tester.tap(railFab.hitTestable());
  await tester.pumpAndSettle();
  if (size == expandedWindow) {
    await tester.tap(find.text('Request'));
    await tester.pumpAndSettle();
  }
  expect(navigator.intents, [const NavIntent('createBeacon')]);
  final l10n = lookupL10n(const Locale('en'));
  final label = l10n.availabilityPausedChip(
    availabilityWhenLabel(
      l10n,
      viewer.state.profile.availability.resumeOn!,
      viewer.today,
    ),
  );
  final chip = inRail(find.byKey(OwnPausedChip.chipKey));
  expect(inRail(find.byType(OwnPausedChip)), findsOneWidget);
  expect(chip, findsOneWidget);
  if (size == shortWindow) {
    await tester.scrollUntilVisible(
      chip,
      40,
      scrollable: inRail(find.byType(Scrollable)),
      maxScrolls: 15,
    );
    await tester.pumpAndSettle();
  }
  expect(chip.hitTestable(), findsOneWidget);
  if (size == expandedWindow) {
    expect(inRail(find.text(label)).hitTestable(), findsOneWidget);
  } else {
    expect(inRail(find.byTooltip(label)), findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.byType(Text)),
      findsNothing,
    );
  }
  for (final confirm in [false, true]) {
    await tester.tap(chip.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(l10n.availabilityResumeConfirmTitle), findsOneWidget);
    expect(viewer.resumes, 0);
    await tester.tap(
      find.text(confirm ? l10n.availabilityResumeNow : l10n.buttonCancel),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.availabilityResumeConfirmTitle), findsNothing);
    expect(chip, confirm ? findsNothing : findsOneWidget);
    expect(viewer.resumes, confirm ? 1 : 0);
  }
  for (final state in [
    Availability.open(),
    const Availability(isLimited: true),
    Availability(resumeOn: viewer.today),
  ]) {
    viewer.setAvailability(state);
    await tester.pumpAndSettle();
    expect(chip, findsNothing, reason: '$state');
  }
  expect(tester.takeException(), isNull);
  expectOneRailAccount();
}
