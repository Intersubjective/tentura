import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/menu_item_label_expectations.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/tag_participants_harness.dart';

void main() {
  testWidgets('participant overflow lists expected entries without Log', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final locale = const Locale('ru');
    final l10n = lookupL10n(locale);
    void action() {}
    Future<void> asyncAction() async {}

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: BeaconOverflowMenu(
            beacon: Beacon(
              createdAt: DateTime.utc(2026, 6, 19),
              updatedAt: DateTime.utc(2026, 6, 19),
              viewerCanForward: true,
            ),
            onForward: action,
            onForwardsGraph: action,
            onWatch: action,
            onCantHelp: asyncAction,
            onComplaint: action,
          ),
        ),
      ),
    );
    await openRequestOverflow(tester);
    expect(
      openOverflowMenuLabels(tester),
      orderedEquals([
        l10n.labelForward,
        l10n.forwardsGraphMenuTitle,
        l10n.actionWatch,
        l10n.actionCantHelp,
        l10n.buttonComplaint,
      ]),
    );
    expect(openOverflowMenuLabels(tester), isNot(contains('Журнал')));
    expect(openOverflowMenuLabels(tester), isNot(contains('Log')));
  });

  testWidgets('participant tagging is opt-in on the shared menu', (
    tester,
  ) async {
    final state = tagParticipantsState();
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: BeaconOverflowMenu(
            beacon: state.beacon,
            onComplaint: () {},
          ),
        ),
      ),
    );
    await openRequestOverflow(tester);
    expect(openOverflowMenuLabels(tester), hasLength(1));
    expect(find.text(tagParticipantsEn), findsNothing);

    await tester.tapAt(const Offset(2, 450));
    await tester.pumpAndSettle();
    expect(openOverflowMenuLabels(tester), isEmpty);
    registerEmptyPeopleTags();
    await pumpTagParticipantsOverflow(tester, state: state);
    await openRequestOverflow(tester);
    await selectTagParticipants(tester, tagParticipantsEn);
  });

  testWidgets(
    'Request overflow keeps action keys and uses shared labels with the proper tone',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final now = DateTime.utc(2026, 6, 19);
      void action() {}
      Future<void> asyncAction() async {}

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: BeaconOverflowMenu(
              beacon: Beacon(
                createdAt: now,
                updatedAt: now,
                viewerCanForward: true,
              ),
              onOpenBeacon: action,
              onRequestStatus: asyncAction,
              onPreviewAsOthers: action,
              onCloseBeacon: asyncAction,
              onCancelBeacon: asyncAction,
              onEdit: action,
              onCreateFrom: asyncAction,
              onCreatePromise: action,
              onUpdatePlan: action,
              onAddPlan: action,
              onOfferHelp: asyncAction,
              onWithdraw: asyncAction,
              onForward: action,
              onForwardsGraph: action,
              onWatch: action,
              onStopWatching: action,
              onCantHelp: asyncAction,
              onMoveToInbox: action,
              onDelete: asyncAction,
              onComplaint: action,
            ),
          ),
        ),
      );
      final button = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();

      for (final id in [
        TestIds.beaconOverflowClose,
        TestIds.beaconOverflowRequestStatus,
        TestIds.beaconOverflowAddPlan,
        TestIds.beaconForward,
      ]) {
        expect(find.byKey(TestIds.key(id)), findsOneWidget, reason: id);
      }
      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowActivity)),
        findsNothing,
        reason: 'Request Log was removed from overflow',
      );

      final destructiveLabels = {l10n.deleteBeacon, l10n.cancelBeacon};
      final menuLabels = <(Widget child, String label, bool destructive)>[];
      for (final element in find.byType(TenturaMenuItemLabel).evaluate()) {
        final menuLabel = element.widget as TenturaMenuItemLabel;
        final row = find.byWidget(menuLabel);
        final labelText = menuLabel.label;
        final subtitle = find.descendant(
          of: row,
          matching: find.text(l10n.actionWatchExplanation),
        );
        expect(
          subtitle,
          labelText == l10n.actionWatch ? findsOneWidget : findsNothing,
          reason: 'Only Follow has the explanation',
        );
        final destructive = destructiveLabels.contains(labelText);
        final scheme = Theme.of(tester.element(row)).colorScheme;
        final tinted = find.descendant(
          of: row,
          matching: find.text(labelText),
        );
        expect(tinted, findsOneWidget);
        expect(
          tester.widget<Text>(tinted).style?.color,
          destructive ? scheme.error : scheme.onSurface,
          reason: labelText,
        );
        menuLabels.add((menuLabel, labelText, destructive));
      }
      expect(
        menuLabels.map((item) => item.$2),
        orderedEquals([
          l10n.openBeacon,
          l10n.beaconStatusSheetTitle,
          l10n.beaconPreviewAsOthers,
          l10n.closeBeacon,
          l10n.cancelBeacon,
          l10n.editBeacon,
          l10n.beaconCreateFromAction,
          l10n.coordinationCreatePromiseAction,
          l10n.beaconRoomActionUpdatePlan,
          l10n.beaconOverflowAddPlan,
          l10n.labelOfferHelp,
          l10n.dialogWithdrawHelpOfferTitle,
          l10n.labelForward,
          l10n.forwardsGraphMenuTitle,
          l10n.actionWatch,
          l10n.actionStopWatching,
          l10n.actionCantHelp,
          l10n.actionMoveToInbox,
          l10n.deleteBeacon,
          l10n.buttonComplaint,
        ]),
      );
      expect(menuLabels.map((item) => item.$2), isNot(contains('Журнал')));
      expect(menuLabels.map((item) => item.$2), isNot(contains('Log')));

      for (final (child, label, destructive) in menuLabels) {
        expectSharedMenuItemLabel(
          child,
          label: label,
          destructive: destructive,
        );
      }
    },
  );
}