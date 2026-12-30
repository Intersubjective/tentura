import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../support/phone_surface.dart';
import '../my_work/requests_title_test_support.dart';
import '../../support/compact_account_chrome.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 8, 14, 15, 30);
  DateTime clock() => fixedNow;
  final todayUtc = availabilityTodayUtc(clock);
  final resumeOn = DateTime.utc(2026, 8, 20);

  Profile pausedProfile() => Profile(
    id: 'U-me',
    displayName: 'Me',
    availability: Availability(resumeOn: resumeOn),
  );

  Future<_TestProfileCubit> pump(
    WidgetTester tester, {
    required Profile profile,
    Locale locale = const Locale('en'),
    bool iconOnly = false,
  }) async {
    final cubit = _TestProfileCubit(profile: profile);
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          appBar: AppBar(
            actions: [
              OwnPausedChip(
                profileCubit: cubit,
                clock: clock,
                iconOnly: iconOnly,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return cubit;
  }

  group('Component styling', () {
    testWidgets('the paused ActionChip opens resume from its 48 px target', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pump(tester, profile: pausedProfile(), locale: const Locale('ru'));
      final chip = find.byKey(OwnPausedChip.chipKey);
      expect(chip, findsOneWidget);
      final region = tester.getRect(chip);
      final l10n = lookupL10n(const Locale('ru'));
      await tester.tapAt(region.topCenter + const Offset(0, 1));
      await tester.pumpAndSettle();
      expect(find.text(l10n.availabilityResumeConfirmTitle), findsOneWidget);
      expect(region.size.shortestSide, greaterThanOrEqualTo(48));
    });
  });

  testWidgets('no chip while open to requests', (tester) async {
    await pump(
      tester,
      profile: const Profile(id: 'U-me', displayName: 'Me'),
    );
    expect(find.byKey(OwnPausedChip.chipKey), findsNothing);
  });

  testWidgets('no chip while only limited', (tester) async {
    await pump(
      tester,
      profile: const Profile(
        id: 'U-me',
        displayName: 'Me',
        availability: Availability(isLimited: true),
      ),
    );
    expect(find.byKey(OwnPausedChip.chipKey), findsNothing);
  });

  testWidgets('paused: the chip names the resume date in English', (
    tester,
  ) async {
    await pump(tester, profile: pausedProfile());
    final l10n = lookupL10n(const Locale('en'));
    final when = availabilityWhenLabel(l10n, resumeOn, todayUtc);
    expect(find.byKey(OwnPausedChip.chipKey), findsOneWidget);
    expect(find.text('Paused until $when'), findsOneWidget);
  });

  testWidgets('paused: the chip names the resume date in Russian', (
    tester,
  ) async {
    await pump(tester, profile: pausedProfile(), locale: const Locale('ru'));
    final l10n = lookupL10n(const Locale('ru'));
    final when = availabilityWhenLabel(l10n, resumeOn, todayUtc);
    expect(find.text('Пауза до $when'), findsOneWidget);
  });

  testWidgets('a pause that has ended shows no chip', (tester) async {
    await pump(
      tester,
      profile: Profile(
        id: 'U-me',
        displayName: 'Me',
        availability: Availability(resumeOn: DateTime.utc(2026, 8, 14)),
      ),
    );
    expect(find.byKey(OwnPausedChip.chipKey), findsNothing);
  });

  testWidgets('tap, then confirm: resumes and the chip goes', (tester) async {
    final cubit = await pump(tester, profile: pausedProfile());
    final l10n = lookupL10n(const Locale('en'));

    await tester.tap(find.byKey(OwnPausedChip.chipKey));
    await tester.pumpAndSettle();
    expect(find.text(l10n.availabilityResumeConfirmTitle), findsOneWidget);
    expect(cubit.resumeCalls, 0);

    await tester.tap(find.text(l10n.availabilityResumeNow));
    await tester.pumpAndSettle();

    expect(cubit.resumeCalls, 1);
    expect(find.byKey(OwnPausedChip.chipKey), findsNothing);
  });

  testWidgets('tap, then cancel: stays paused', (tester) async {
    final cubit = await pump(tester, profile: pausedProfile());
    final l10n = lookupL10n(const Locale('en'));

    await tester.tap(find.byKey(OwnPausedChip.chipKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.buttonCancel));
    await tester.pumpAndSettle();

    expect(cubit.resumeCalls, 0);
    expect(find.byKey(OwnPausedChip.chipKey), findsOneWidget);
  });

  testWidgets('icon-only form names the date in its tooltip and resumes', (
    tester,
  ) async {
    final cubit = await pump(tester, profile: pausedProfile(), iconOnly: true);
    final l10n = lookupL10n(const Locale('en'));
    final when = availabilityWhenLabel(l10n, resumeOn, todayUtc);
    expect(find.byTooltip('Paused until $when'), findsOneWidget);

    await tester.tap(find.byKey(OwnPausedChip.chipKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.availabilityResumeNow));
    await tester.pumpAndSettle();
    expect(cubit.resumeCalls, 1);
  });

  group('Requests toolbar pause control', () {
    setUpRequestsTitleTests();
    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'Requests keeps the paused row without an account action in $locale',
        (tester) async {
          final today = availabilityTodayUtc();
          final until = addUtcCalendarDays(today, 30);
          final cubit = _TestProfileCubit(
            profile: Profile(
              id: requestsTestViewerId,
              displayName: requestsTestViewerName,
              availability: Availability(resumeOn: until),
            ),
          );
          await GetIt.I.unregister<ProfileCubit>();
          GetIt.I.registerSingleton<ProfileCubit>(
            cubit,
            dispose: (cubit) => cubit.close(),
          );
          await mountRequests(
            tester,
            stubRequestsDesk(loadedRequests(inProgress: 1)),
            size: kPhoneSurface,
            locale: locale,
          );
          final l10n = lookupL10n(locale);
          final chip = descendantOf(
            requestsBar,
            find.byKey(OwnPausedChip.chipKey),
          );
          final short = availabilityWhenShortLabel(l10n, until, today);
          final full = l10n.availabilityPausedChip(
            availabilityWhenLabel(l10n, until, today),
          );
          expect(chip.hitTestable(), findsOneWidget);
          final date = descendantOf(chip, find.text(short));
          expect(date, findsOneWidget);
          expectWholeToolbarText(tester, date);
          expect(
            descendantOf(requestsBar, find.byTooltip(full)),
            findsOneWidget,
          );
          expect(find.bySemanticsLabel(full), findsOneWidget);
          expect(tester.getSize(requestsBar).height, 84);
          await tester.tap(chip.hitTestable());
          await tester.pumpAndSettle();
          expect(
            find.text(l10n.availabilityResumeConfirmTitle),
            findsOneWidget,
          );
          await tester.tap(find.text(l10n.buttonCancel));
          await tester.pumpAndSettle();
          expect(chip.hitTestable(), findsOneWidget);
          expect(cubit.resumeCalls, 0);
          await tester.tap(chip.hitTestable());
          await tester.pumpAndSettle();
          await tester.tap(find.text(l10n.availabilityResumeNow));
          await tester.pumpAndSettle();
          expect(cubit.resumeCalls, 1);
          expect(chip, findsNothing);
          expect(tester.getSize(requestsBar).height, 56);
          for (final status in [
            Availability.open(),
            const Availability(isLimited: true),
            Availability(resumeOn: today),
          ]) {
            cubit.setAvailability(status);
            await tester.pumpAndSettle();
            expect(chip, findsNothing);
            expect(tester.getSize(requestsBar).height, 56);
          }
          expect(tester.takeException(), isNull);
          expectNoToolbarAccount(requestsBar, l10n);
        },
      );
    }
  });
}

final class _TestProfileCubit extends Cubit<ProfileState>
    implements ProfileCubit {
  _TestProfileCubit({required Profile profile})
    : super(ProfileState(profile: profile));

  int resumeCalls = 0;

  void setAvailability(Availability availability) => emit(
    state.copyWith(profile: state.profile.copyWith(availability: availability)),
  );

  @override
  bool get isAvailabilityResumeInFlight => false;

  @override
  Future<void> resumeAvailability() async {
    resumeCalls++;
    emit(
      state.copyWith(
        profile: state.profile.copyWith(availability: Availability.open()),
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
