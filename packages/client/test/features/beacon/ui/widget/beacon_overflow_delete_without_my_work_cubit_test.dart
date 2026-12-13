import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/domain/exception.dart';
import 'package:tentura/features/beacon/ui/util/beacon_delete_ui.dart';
import 'package:tentura/features/beacon/ui/util/beacon_lifecycle_ui.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../ui/effect/fake_ui_effect_port.dart';
import '../../../beacon_view/beacon_view_case_test_support.dart';
import '../../../beacon_view/beacon_view_screen_harness.dart';

class _RejectingDeleteRepository extends TrackingBeaconRepository {
  final deleteAttempts = <String>[];

  @override
  Future<void> delete(String id) async {
    deleteAttempts.add(id);
    throw const BeaconDeleteException(
      'Cannot delete a request that ever had a committer',
    );
  }
}

/// Mirrors request-detail overflow delete: show [confirmBeaconDelete] without
/// reading [MyWorkCubit] (absent on the root BeaconView stack).
Future<void> _onDeleteFromDetail(
  BuildContext context,
  Beacon beacon,
) async {
  if (!context.mounted) return;
  await confirmBeaconDelete(
    context,
    status: beacon.status,
    hasEverHadCommitter: beaconDeleteBlockedByCommitters(beacon),
  );
}

void main() {
  testWidgets(
    'Request overflow offers only eligible management actions and keeps a rejected deletion on screen',
    (tester) async {
      addTearDown(unregisterBeaconViewHarnessGetIt);
      final author = beaconViewHarnessAuthorState(beaconId: 'Blinked000001');
      final beacon = author.beacon;
      final en = lookupL10n(const Locale('en'));
      final effects = FakeUiEffectPort();
      Future<_RejectingDeleteRepository> loadRequest({
        required Beacon request,
        required Profile viewer,
        required bool canDelete,
      }) async {
        final repository = _RejectingDeleteRepository()
          ..fetchByIdHandler = (id) async {
            expect(id, request.id);
            return request;
          };
        addTearDown(repository.dispose);
        final cubit = BeaconViewCubit(
          id: request.id,
          myProfile: viewer,
          beaconViewCase: buildTestBeaconViewCase(
            beaconRepo: repository,
            displayRepo: FakeBeaconDisplayRepository(
              rows: [
                BeaconDisplayStatusDto(
                  beaconId: request.id,
                  status: request.status,
                  phase: BeaconCoordinationPhase.lookingForHelpers,
                  suggestedAction: BeaconPhasePrimaryAction.none,
                  slot2Kind: BeaconPhaseSlot2Kind.none,
                  tier: BeaconDisplayTier.coordination,
                  canDelete: canDelete,
                  everAcknowledgedCommitterCount: canDelete ? 0 : 1,
                ),
              ],
            ),
          ),
          effects: effects,
        );
        addTearDown(cubit.close);
        for (
          var i = 0;
          i < 30 &&
              (!cubit.state.beaconContextLoaded ||
                  cubit.state.displayStatus == null);
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(repository.fetchByIdCalls, greaterThan(0));
        expect(cubit.state.beaconContextLoaded, isTrue);
        expect(cubit.state.displayStatus?.canDelete, canDelete);
        expect(cubit.state.isBeaconMine, viewer.id == request.author.id);
        await pumpBeaconViewHarness(
          tester,
          size: kBeaconViewHarnessCompact,
          beaconState: cubit.state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(),
          scaffoldMessengerKey: snackbarKey,
          appBuilder: (_, child) =>
              UiEffectHandler(effects: effects, child: child!),
        );
        return repository;
      }

      Future<void> openOverflow() async {
        final menu = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
        expect(menu, findsOneWidget);
        await tester.tap(menu);
        await tester.pumpAndSettle();
      }

      final repository = await loadRequest(
        request: beacon,
        viewer: author.myProfile,
        canDelete: true,
      );
      await openOverflow();
      final delete = find.text(en.deleteBeacon);
      final archive = find.text(en.myWorkArchive);
      expect(delete, findsOneWidget);
      expect(archive, findsNothing);
      // The eligibility read says Delete is allowed, but a committer was
      // admitted before the mutation acquired its lock.
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.text(en.beaconDeleteOpenTitle), findsOneWidget);
      await tester.tap(find.text(en.buttonDelete));
      await tester.pumpAndSettle();
      expect(repository.deleteAttempts, [beacon.id]);
      expect(
        find.text(en.beaconDeleteFailedRetry, findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(BeaconViewScreen), findsOneWidget);
      expect((GetIt.I<AppNavigator>() as FakeAppNavigator).intents, isEmpty);
      expect(tester.takeException(), isNull);

      // Same Request, now with committer history in the repository reads.
      final committed = beacon.copyWith(
        status: BeaconStatus.needsMoreHelp,
        helpOfferCount: 1,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await loadRequest(
        request: committed,
        viewer: const Profile(id: 'visitor', displayName: 'Visitor'),
        canDelete: false,
      );
      await openOverflow();
      expect(delete, findsNothing);
      expect(archive, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await loadRequest(
        request: committed,
        viewer: author.myProfile,
        canDelete: false,
      );
      await openOverflow();
      expect(archive, findsOneWidget);
      expect(delete, findsNothing);
    },
  );

  testWidgets(
    'Delete Request shows confirm dialog without MyWorkCubit in tree',
    (tester) async {
      final t = DateTime.utc(2026, 6, 20);
      final beacon = Beacon(
        id: 'b1',
        title: 'T',
        author: const Profile(id: 'a', displayName: 'A'),
        createdAt: t,
        updatedAt: t,
        status: BeaconStatus.open,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('en'),
          home: TenturaResponsiveScope(
            child: Scaffold(
              appBar: AppBar(
                actions: [
                  Builder(
                    builder: (context) => BeaconOverflowMenu(
                      beacon: beacon,
                      onDelete: () => _onDeleteFromDetail(context, beacon),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(TestIds.key(TestIds.beaconOverflowMenu)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete request'));
      await tester.pumpAndSettle();

      expect(find.text('Delete request?'), findsOneWidget);
    },
  );
}
