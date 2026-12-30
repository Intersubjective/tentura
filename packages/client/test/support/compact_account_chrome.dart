import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../features/home/ui/rail_account_status_expectations.dart';
import 'profile_screen_harness.dart';

void expectNoToolbarAccount(Finder bar, L10n l10n) {
  expect(bar, findsOneWidget);
  expect(inside(bar, find.byType(AccountNavBarAvatar)), findsNothing);
  expect(inside(bar, find.byType(TenturaAvatar)), findsNothing);
  expect(inside(bar, find.byTooltip(l10n.profile)), findsNothing);
}

RailStatusProfile registerPausedToolbarProfile() {
  final viewer = RailStatusProfile(availabilityTodayUtc());
  GetIt.I.registerSingleton<ProfileCubit>(viewer);
  addTearDown(() async {
    if (GetIt.I.isRegistered<ProfileCubit>()) {
      await GetIt.I.unregister<ProfileCubit>();
    }
    await viewer.close();
  });
  return viewer;
}

Future<void> expectCompactPausedToolbar(
  WidgetTester tester, {
  required Finder bar,
  required Finder title,
  required RailStatusProfile viewer,
}) async {
  final l10n = L10n.of(tester.element(bar))!;
  final until = viewer.state.profile.availability.resumeOn!;
  final chip = inside(bar, find.byKey(OwnPausedChip.chipKey));
  expect(inside(bar, find.byType(OwnPausedChip)), findsOneWidget);
  expect(chip.hitTestable(), findsOneWidget);
  final date = inside(
    chip,
    find.text(availabilityWhenShortLabel(l10n, until, viewer.today)),
  );
  expect(date, findsOneWidget);
  expectWholeToolbarText(tester, date);
  final full = l10n.availabilityPausedChip(
    availabilityWhenLabel(l10n, until, viewer.today),
  );
  expect(inside(bar, find.byTooltip(full)), findsOneWidget);
  expect(find.bySemanticsLabel(full), findsOneWidget);
  final rectangle = tester.getRect(chip);
  expect(rectangle.width, lessThanOrEqualTo(375 * .4 + .5));
  expect(title.hitTestable(), findsOneWidget);
  expect(rectangle.overlaps(tester.getRect(title)), isFalse);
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
  for (final status in [
    Availability.open(),
    const Availability(isLimited: true),
    Availability(resumeOn: viewer.today),
  ]) {
    viewer.setAvailability(status);
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
  }
  expect(tester.takeException(), isNull);
  expectNoToolbarAccount(bar, l10n);
}

void expectWholeToolbarText(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  expect(paragraph.didExceedMaxLines, isFalse);
  expect(
    paragraph.size.width,
    greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5),
  );
}
