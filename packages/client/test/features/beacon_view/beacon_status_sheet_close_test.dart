// #444: the Request status sheet had no Cancel or ✕.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_initial_load_test.dart';
import 'beacon_view_screen_harness.dart';

class _RecordingCloseCubit extends BeaconViewCubit {
  _RecordingCloseCubit(BeaconViewState ready)
    : super(
        id: ready.beacon.id,
        myProfile: ready.myProfile,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: TrackingBeaconRepository()
            ..fetchByIdHandler = (_) async => ready.beacon,
        ),
        effects: FakeUiEffectPort(),
      );

  final requests = <bool>[];

  void showReadyState(BeaconViewState state) => emit(state);

  @override
  Future<BeaconCloseResult?> closeBeacon({
    required bool expectedRequiresReviewWindow,
  }) async {
    requests.add(expectedRequiresReviewWindow);
    return BeaconCloseResult(
      beaconId: state.beacon.id,
      state: BeaconStatus.reviewOpen.smallintValue,
    );
  }
}

void main() {
  group('Close request entry points', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    testWidgets(
      'the overflow and author card share the policy-aware Final check sheet',
      (tester) async {
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        final author = beaconViewHarnessAuthorState();
        final state = author.copyWith(
          beacon: author.beacon.copyWith(status: BeaconStatus.enoughHelp),
          displayStatus: BeaconDisplayStatusDto(
            beaconId: author.beacon.id,
            status: BeaconStatus.enoughHelp,
            phase: BeaconCoordinationPhase.enoughHelpInMotion,
            suggestedAction: BeaconPhasePrimaryAction.none,
            slot2Kind: BeaconPhaseSlot2Kind.none,
            tier: BeaconDisplayTier.coordination,
            everAcknowledgedCommitterCount: 3,
          ),
          offersRead: BeaconContextSlice.loaded,
          helpOffers: [
            for (var i = 0; i < 3; i++)
              TimelineHelpOffer(
                user: Profile(id: 'helper-$i', displayName: 'Helper $i'),
                stakeState: CommitmentStakeState.acknowledged,
                message: 'Help with transport',
                createdAt: kBeaconViewHarnessNow,
                updatedAt: kBeaconViewHarnessNow,
              ),
          ],
        );
        final cubit = (await tester.runAsync(() async {
          final cubit = _RecordingCloseCubit(state);
          addTearDown(cubit.close);
          await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
          return cubit;
        }))!..showReadyState(state);
        final harness = await pumpBeaconViewHarness(
          tester,
          size: kBeaconViewHarnessCompact,
          beaconState: state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(),
        );
        try {
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final title = find.textContaining(
            RegExp(r'^Close request(?:…|\.\.\.)$'),
          );
          final authorCardEntry = find.descendant(
            of: find.byType(BeaconOperationalHeaderCard),
            matching: title,
          );
          final authorEntries = authorCardEntry.evaluate().length;
          final overflow = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
          expect(overflow, findsOneWidget);
          await tester.tap(overflow);
          await tester.pumpAndSettle();
          final overflowEntry = title.hitTestable();
          expect(
            {
              'author card': authorEntries,
              'overflow': overflowEntry.evaluate().length,
            },
            {'author card': 1, 'overflow': 1},
          );
          Future<(String?, Type)> startFinalCheck(
            Finder entry,
            int writesBeforeTap,
          ) async {
            await tester.ensureVisible(entry);
            await tester.tap(entry);
            await tester.pumpAndSettle();
            final explanation = find.text(
              l10n.beaconCloseSheetBranchWrappingUp,
            );
            expect(explanation, findsOneWidget);
            // The shared adaptive sheet has one named close route and the
            // explanation and its policy action belong to its content.
            final route = ModalRoute.of(tester.element(explanation));
            expect(route?.settings.name, 'beacon.close-confirm');
            final sheet = find.ancestor(
              of: explanation,
              matching: find.byType(TenturaSheetBody),
            );
            expect(sheet, findsOneWidget);
            final identity = (
              route?.settings.name,
              tester.widget(sheet).runtimeType,
            );
            final primary = find.descendant(
              of: sheet,
              matching: find.byKey(TestIds.key(TestIds.beaconCloseConfirm)),
            );
            expect(primary, findsOneWidget);
            expect(cubit.requests, hasLength(writesBeforeTap));
            await tester.ensureVisible(primary);
            await tester.tap(primary);
            await tester.pumpAndSettle();
            expect(cubit.requests, List.filled(writesBeforeTap + 1, true));
            expect(sheet, findsNothing);
            return identity;
          }

          final overflowSheet = await startFinalCheck(overflowEntry, 0);
          expect(await startFinalCheck(authorCardEntry, 1), overflowSheet);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await harness.host.close();
            await harness.threadsCubit.close();
          });
        }
      },
    );
  });

  _testHeader(
    kPhoneSurface,
    const Locale('ru'),
    'Расширенные изменения. Для обычных изменений используйте основное действие в запросе.',
  );
  _testHeader(
    const Size(1280, 800),
    const Locale('en'),
    'Advanced changes. For routine changes, use the main action on the Request.',
  );
}

void _testHeader(Size size, Locale locale, String hint) {
  const author = Profile(id: 'Uauthor', displayName: 'Author');
  const beaconId = 'Bstatus01';

  testWidgets('the status header and Close work at $size', (tester) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cubit = (await tester.runAsync(() async {
      final cubit = BeaconViewCubit(
        id: beaconId,
        myProfile: author,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: TrackingBeaconRepository()
            ..fetchByIdHandler = (_) async => Beacon(
              id: beaconId,
              title: 'Status beacon',
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              author: author,
            ),
        ),
        effects: FakeUiEffectPort(),
      );
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      return cubit;
    }))!;
    addTearDown(cubit.close);
    final l10n = lookupL10n(locale);

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showBeaconViewUpdateStatusSheet(
                    ctx,
                    cubit.state,
                    cubit,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.beaconStatusSheetTitle), findsOneWidget);
    expect(
      tester.widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader)).title,
      l10n.beaconStatusSheetTitle,
    );

    expect(find.text(hint), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip(l10n.buttonClose));
    await tester.pumpAndSettle();

    expect(find.text(l10n.beaconStatusSheetTitle), findsNothing);
  });
}
