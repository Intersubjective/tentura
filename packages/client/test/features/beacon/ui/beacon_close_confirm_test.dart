import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../support/confirm_flow.dart';
import '../../../support/request_close_choices.dart'
    show expectChoice, expectNoChoice;
import '../../../support/request_close_wire.dart' show CloseWire, ru;
import '../../beacon_view/beacon_view_screen_harness.dart';

const _author = Profile(id: 'U1', displayName: 'Author');

class _Viewer extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _author);

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _Work extends Fake implements MyWorkCubit {
  @override
  bool canHide(Beacon beacon) => false;

  @override
  MyWorkState get state => const MyWorkState();

  @override
  Stream<MyWorkState> get stream => const Stream.empty();
}

class _Closure extends Fake implements ClosureRepository {
  final closed = <String>[];

  @override
  Future<BeaconCloseResult> beaconClose({
    required String beaconId,
    bool successConfirmed = false,
  }) async {
    closed.add(beaconId);
    return BeaconCloseResult(beaconId: beaconId, state: 1);
  }
}

class _Detail extends Cubit<BeaconViewState> implements BeaconViewCubit {
  _Detail(super.initialState);

  final closeRequests = <bool>[];

  @override
  String get beaconId => state.beacon.id;

  @override
  Profile get author => state.beacon.author;

  @override
  bool get isAdmissionBlocked => false;

  @override
  bool get coordinationDeniesAdmission => false;

  @override
  RoomCapabilities get capabilities => const RoomCapabilities.request();

  @override
  Stream<void> get changes => stream.map((_) {});

  @override
  Future<void> refreshClosureState() async {}

  @override
  Future<BeaconCloseResult?> closeBeacon({
    required bool expectedRequiresReviewWindow,
    bool successConfirmed = false,
  }) async {
    closeRequests.add(expectedRequiresReviewWindow);
    return BeaconCloseResult(beaconId: beaconId, state: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'the same confirmation actions show a result choice only when My Work supplies it',
    (tester) async {
      final l10n = lookupL10n(ru);
      final key = TestIds.key(TestIds.beaconCloseConfirm);
      final dialog = find.byType(TenturaConfirmDialog);
      final cancel = find.text(l10n.buttonCancel);
      final confirm = find.byKey(key);
      void expectActions() {
        expect(dialog, findsOneWidget);
        for (final item in [
          find.text(l10n.confirmBeaconClose),
          cancel,
          confirm,
        ]) {
          expect(find.descendant(of: dialog, matching: item), findsOneWidget);
        }
        expect(
          find.descendant(of: confirm, matching: find.text(l10n.closeBeacon)),
          findsOneWidget,
        );
      }

      // Identical labels and key are not themselves an opt-in to extra content.
      await tester.pumpWidget(confirmFlowApp(const Scaffold(body: SizedBox())));
      final decision = TenturaConfirmDialog.show(
        context: tester.element(find.byType(Scaffold)),
        title: l10n.confirmBeaconClose,
        confirmLabel: l10n.closeBeacon,
        cancelLabel: l10n.buttonCancel,
        confirmKey: key,
      );
      await tester.pumpAndSettle();
      expectActions();
      expectNoChoice();
      await tapAndSettle(tester, cancel);
      expect(await decision, isFalse);
      expect(dialog, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      final card = CloseWire(tester, card: true);
      await card.mount();
      await card.open();
      expectActions();
      expectChoice(tester, false);
      expect(
        find.descendant(of: dialog, matching: find.byType(Checkbox)),
        findsOneWidget,
      );
    },
  );

  testWidgets('the Request close key closes once and Cancel comes first', (
    tester,
  ) async {
    await useConfirmPhone(tester);
    final closure = _Closure();
    GetIt.I.pushNewScope();
    addTearDown(GetIt.I.popScope);
    GetIt.I.registerSingleton<ClosureRepository>(closure);
    final l10n = lookupL10n(const Locale('ru'));
    await tester.pumpWidget(
      confirmFlowApp(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _Viewer()),
            BlocProvider<MyWorkCubit>.value(value: _Work()),
          ],
          child: Scaffold(
            body: MyWorkCardRouter(
              vm: MyWorkCardViewModel(
                beacon: Beacon.empty.copyWith(
                  id: 'B1',
                  title: 'Find volunteers',
                  author: _author,
                  status: BeaconStatus.open,
                ),
                beaconId: 'B1',
                role: MyWorkCardRole.authored,
                kind: MyWorkCardKind.authoredActive,
                displayStatus: const BeaconDisplayStatusDto(
                  beaconId: 'B1',
                  status: BeaconStatus.open,
                  phase: BeaconCoordinationPhase.openFloor,
                  suggestedAction: BeaconPhasePrimaryAction.none,
                  slot2Kind: BeaconPhaseSlot2Kind.none,
                  tier: BeaconDisplayTier.public,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tapAndSettle(
        tester,
        find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
      );
      await tapAndSettle(tester, find.text(l10n.requestCloseAction));
    }

    await open();
    expect(find.text(l10n.confirmBeaconClose), findsOneWidget);
    final confirm = find.byKey(const ValueKey('beacon.close.confirm'));
    final cancel = find.text(l10n.buttonCancel);
    final sharedDialog = find.byType(TenturaConfirmDialog).evaluate().length;
    await tapAndSettle(tester, cancel);
    expect(closure.closed, isEmpty);
    await open();
    final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
    await tapAndSettle(tester, confirm);
    expect(closure.closed, ['B1']);
    expect(find.text(l10n.confirmBeaconClose), findsNothing);
    expect(
      confirmLast,
      isTrue,
      reason: 'Cancel must appear before Close request',
    );
    expect(sharedDialog, 1);
  });

  testWidgets(
    'Request detail closes once through its status confirmation key',
    (tester) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final author = beaconViewHarnessAuthorState();
      final state = author.copyWith(
        beacon: author.beacon.copyWith(status: BeaconStatus.open),
        displayStatus: BeaconDisplayStatusDto(
          beaconId: author.beacon.id,
          status: BeaconStatus.open,
          phase: BeaconCoordinationPhase.openFloor,
          suggestedAction: BeaconPhasePrimaryAction.none,
          slot2Kind: BeaconPhaseSlot2Kind.none,
          tier: BeaconDisplayTier.public,
        ),
      );
      final detail = _Detail(state);
      addTearDown(detail.close);
      await pumpBeaconViewHarness(
        tester,
        size: const Size(390, 1200),
        beaconState: state,
        threadsState: beaconViewHarnessThreadsState(),
        beaconViewCubit: detail,
        locale: locale,
      );
      Future<void> open() async {
        await tapAndSettle(
          tester,
          find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
        );
        await tapAndSettle(tester, find.text(l10n.beaconStatusSheetTitle));
        await tapAndSettle(tester, find.text(l10n.beaconStatusRowClosed));
      }

      // Detail keeps its readiness-aware status sheet, not the My Work dialog.
      final key = find.byKey(const ValueKey('beacon.close.confirm'));
      await open();
      expect(key, findsOneWidget);
      expect(find.text(l10n.beaconCloseSheetPrematureTitle), findsOneWidget);
      final cancel = find.text(l10n.beaconCloseSheetActionKeepActive);
      await tapAndSettle(tester, cancel);
      expect(key, findsNothing);
      expect(detail.closeRequests, isEmpty);
      await open();
      await tapAndSettle(tester, key);
      expect(key, findsNothing);
      expect(detail.closeRequests, [false]);
    },
  );
}
