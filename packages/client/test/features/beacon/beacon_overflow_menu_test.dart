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
import '../../support/tag_participants_harness.dart';

void main() {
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
          body: BeaconOverflowMenu(beacon: state.beacon, onActivityLog: () {}),
        ),
      ),
    );
    await openRequestOverflow(tester);
    expect(find.byType(PopupMenuItem<String>), findsOneWidget);
    expect(find.text(tagParticipantsEn), findsNothing);

    await tester.tapAt(const Offset(2, 450));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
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
      var activityOpens = 0;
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
              onActivityLog: () => activityOpens++,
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
        TestIds.beaconOverflowActivity,
        TestIds.beaconOverflowAddPlan,
        TestIds.beaconForward,
      ]) {
        expect(find.byKey(TestIds.key(id)), findsOneWidget, reason: id);
      }
      final items = find.byType(PopupMenuItem<String>);
      final destructiveLabels = {l10n.deleteBeacon, l10n.cancelBeacon};
      final menuLabels = <(Widget?, String, bool)>[];
      for (final element in items.evaluate()) {
        final item = element.widget as PopupMenuItem<String>;
        final row = find.byWidget(item);
        final subtitle = find.descendant(
          of: row,
          matching: find.text(l10n.actionWatchExplanation),
        );
        final text = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (w) => w is Text && w.data != l10n.actionWatchExplanation,
          ),
        );
        expect(text, findsOneWidget);
        final widget = tester.widget<Text>(text);
        final label = widget.data!;
        expect(
          subtitle,
          label == l10n.actionWatch ? findsOneWidget : findsNothing,
          reason: 'Only Follow has the explanation',
        );
        final destructive = destructiveLabels.contains(label);
        final scheme = Theme.of(tester.element(text)).colorScheme;
        expect(
          widget.style?.color,
          destructive ? scheme.error : scheme.onSurface,
          reason: label,
        );
        menuLabels.add((item.child, label, destructive));
      }
      expect(
        menuLabels.map((item) => item.$2),
        containsAll([...destructiveLabels, l10n.labelBeaconTabLog]),
      );

      final activity = find.byKey(TestIds.key(TestIds.beaconOverflowActivity));
      expect(activityOpens, 0);
      await tester.tap(activity);
      await tester.pumpAndSettle();
      expect(activityOpens, 1);
      expect(items, findsNothing);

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
