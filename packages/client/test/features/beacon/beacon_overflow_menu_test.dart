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
import '../../support/typography_expectations.dart';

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

  testWidgets("the author's wrap-up menu fits a small phone whole", (
    tester,
  ) async {
    // Labels wrap as on the phone, not as in the wide test font.
    await loadBundledBodyFont();
    // The view, not only the surface: the width class comes from MediaQuery.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 6, 19);
    void action() {}
    Future<void> asyncAction() async {}
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconOverflowMenu(
              beacon: Beacon(createdAt: now, updatedAt: now),
              onRequestStatus: asyncAction,
              onActivityLog: action,
              onPreviewAsOthers: action,
              onCloseNow: asyncAction,
              onEdit: action,
              onCreateFrom: asyncAction,
              onAddPlan: action,
              onArchive: asyncAction,
              onForwardsGraph: action,
              onTagParticipants: asyncAction,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(TestIds.key(TestIds.beaconOverflowMenu)));
    await tester.pumpAndSettle();
    final rows = find.byType(ListTile);
    expect(rows, findsNWidgets(10));
    for (var i = 0; i < 10; i++) {
      final row = tester.getRect(rows.at(i));
      expect(row.height, greaterThanOrEqualTo(48));
      expect(row.bottom, lessThanOrEqualTo(kPhoneSurface.height));
    }
    final list = Scrollable.of(tester.element(rows.last)).position;
    expect(list.maxScrollExtent, 0);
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
              onSumUp: asyncAction,
              onCloseNow: asyncAction,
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
        TestIds.beaconOverflowSumUp,
        TestIds.beaconOverflowCloseNow,
        TestIds.beaconOverflowRequestStatus,
        TestIds.beaconOverflowActivity,
        TestIds.beaconOverflowAddPlan,
        TestIds.beaconForward,
      ]) {
        expect(find.byKey(TestIds.key(id)), findsOneWidget, reason: id);
      }
      final destructiveLabels = {l10n.deleteBeacon, l10n.cancelBeacon};
      final explanations = {
        l10n.actionWatch: l10n.actionWatchExplanation,
        l10n.closureAuthorTitle: l10n.beaconHudActEffectSumUp,
        l10n.beaconReviewCloseNowAction: l10n.beaconHudActEffectCloseNow,
      };
      final menuLabels = <(Widget child, String label, bool destructive)>[];
      for (final element in find.byType(TenturaMenuItemLabel).evaluate()) {
        final menuLabel = element.widget as TenturaMenuItemLabel;
        final row = find.byWidget(menuLabel);
        final labelText = menuLabel.label;
        expect(
          menuLabel.subtitle,
          explanations[labelText],
          reason: 'Only Follow and the wrap-up actions explain themselves',
        );
        if (menuLabel.subtitle case final explanation?) {
          expect(
            find.descendant(of: row, matching: find.text(explanation)),
            findsOneWidget,
          );
        }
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
        containsAll([
          ...destructiveLabels,
          ...explanations.keys,
          l10n.labelBeaconTabLog,
        ]),
      );

      final activity = find.byKey(TestIds.key(TestIds.beaconOverflowActivity));
      expect(activityOpens, 0);
      await tester.tap(activity);
      await tester.pumpAndSettle();
      expect(activityOpens, 1);
      expect(find.byType(TenturaMenuItemLabel), findsNothing);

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
