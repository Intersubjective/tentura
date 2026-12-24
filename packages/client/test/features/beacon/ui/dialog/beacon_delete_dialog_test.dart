import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/features/beacon/ui/dialog/beacon_delete_dialog.dart';
import 'package:tentura/features/beacon/ui/util/beacon_delete_ui.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/confirm_flow.dart';

class _Request extends Fake implements BeaconViewCubit {
  final deleted = <String>[];

  @override
  Future<void> delete(String beaconId) async => deleted.add(beaconId);
}

class _Navigation extends Fake implements ScreenCubit {}

void main() {
  testWidgets('blocked delete dialog shows archive action', (tester) async {
    var archived = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: BeaconDeleteDialog(
          onArchive: () async => archived = true,
        ),
      ),
    );

    expect(find.text('Cannot delete'), findsOneWidget);
    expect(find.text('Archive'), findsOneWidget);
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(archived, isTrue);
  });

  for (final withArchive in [false, true]) {
    testWidgets(
      'blocked Request deletion only dismisses or archives (${withArchive ? 'archive available' : 'OK only'})',
      (tester) async {
        await useConfirmPhone(tester);
        final l10n = lookupL10n(const Locale('ru'));
        final results = <bool?>[];
        var archives = 0;
        final open = find.text(l10n.deleteBeacon);
        await tester.pumpWidget(
          confirmFlowApp(
            Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => results.add(
                    await confirmBeaconDelete(
                      context,
                      status: BeaconStatus.open,
                      hasEverHadCommitter: true,
                      onArchive: withArchive
                          ? () async {
                              archives++;
                            }
                          : null,
                    ),
                  ),
                  child: Text(l10n.deleteBeacon),
                ),
              ),
            ),
          ),
        );
        await tapAndSettle(tester, open);
        expect(find.text(l10n.beaconDeleteBlockedTitle), findsOneWidget);
        expect(find.text(l10n.beaconDeleteBlockedBody), findsOneWidget);
        final ok = find.text(l10n.buttonOk);
        final archive = find.text(l10n.myWorkArchive);
        expect(ok, findsOneWidget);
        expect(
          find.widgetWithText(TextButton, l10n.myWorkArchive),
          withArchive ? findsOneWidget : findsNothing,
        );
        expect(find.byType(FilledButton), findsNothing);
        expect(find.text(l10n.buttonDelete), findsNothing);
        await tapAndSettle(tester, ok);
        expect(archives, 0);
        if (withArchive) {
          await tapAndSettle(tester, open);
          await tapAndSettle(tester, archive);
          expect(archives, 1);
        }
        expect(results, everyElement(isNot(true)));
        expect(results, hasLength(withArchive ? 2 : 1));
        expect(find.text(l10n.beaconDeleteBlockedTitle), findsNothing);
      },
    );
  }

  final l10n = lookupL10n(const Locale('ru'));
  for (final (status, title, body) in [
    (
      BeaconStatus.draft,
      l10n.beaconDeleteDraftTitle,
      l10n.beaconDeleteDraftBody,
    ),
    (BeaconStatus.open, l10n.beaconDeleteOpenTitle, l10n.beaconDeleteOpenBody),
    (
      BeaconStatus.closed,
      l10n.confirmBeaconRemoval,
      l10n.beaconDeleteGenericBody,
    ),
  ]) {
    testWidgets(
      'deleting a Request in ${status.name} status explains why and requires Delete after Cancel',
      (tester) async {
        await useConfirmPhone(tester);
        final actions = _Request();
        const author = Profile(id: 'U1');
        final state = BeaconViewState(
          beacon: Beacon.empty.copyWith(
            id: 'B1',
            author: author,
            status: status,
          ),
          myProfile: author,
          displayStatus: BeaconDisplayStatusDto(
            beaconId: 'B1',
            status: status,
            phase: BeaconCoordinationPhase.openFloor,
            suggestedAction: BeaconPhasePrimaryAction.none,
            slot2Kind: BeaconPhaseSlot2Kind.none,
            tier: BeaconDisplayTier.public,
            canDelete: true,
          ),
        );
        await tester.pumpWidget(
          confirmFlowApp(
            Builder(
              builder: (context) => Scaffold(
                appBar: AppBar(
                  actions: [
                    beaconViewAppBarOverflow(
                      context: context,
                      state: state,
                      cubit: actions,
                      screenCubit: _Navigation(),
                      l10n: l10n,
                      onAuthorManageStatus: () async {},
                      onActivityLog: () {},
                      inRoomSurface: false,
                      onItemsTabRefresh: () {},
                    ),
                  ],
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
          await tapAndSettle(tester, find.text(l10n.deleteBeacon));
        }

        await open();
        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        final confirm = find.text(l10n.buttonDelete);
        final cancel = find.text(l10n.buttonCancel);
        final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
        final colors = captureDestructiveColors(tester, l10n.buttonDelete);
        expect(colors.actual, colors.expected);
        expect(tester.takeException(), isNull);
        final sharedDialog = find
            .byType(TenturaConfirmDialog)
            .evaluate()
            .length;
        await tapAndSettle(tester, cancel);
        expect(actions.deleted, isEmpty);
        await open();
        await tapAndSettle(tester, confirm);
        expect(actions.deleted, ['B1']);
        expect(find.text(title), findsNothing);
        expect(confirmLast, isTrue, reason: 'Cancel must appear before Delete');
        expect(sharedDialog, 1);
      },
    );
  }
}
