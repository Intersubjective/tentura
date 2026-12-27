import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';

Finder get requestDetailHeader => find.byType(BeaconDetailHeader);

/// The lifecycle status, once per screen: in the toolbar over a phone's
/// Overview, else above the title in the header.
Finder get requestStatusPill =>
    inside(requestHeaderOrToolbarTitle, find.byType(TenturaStatusPill));

Finder get requestHeaderOrToolbarTitle => find.byWidgetPredicate(
  (widget) => widget is BeaconDetailHeader || widget is BeaconViewToolbarTitle,
  description: 'the Request header or toolbar title',
);

Finder inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

void expectNoAppBarTitleText(WidgetTester tester) {
  final bar = find.byType(AppBar);
  expect(bar, findsOneWidget);
  final title = tester.widget<AppBar>(bar).title;
  if (title == null) return;
  final titleSlot = find.byWidget(title);
  expect(titleSlot, findsOneWidget);
  // The split toolbar also puts its People action into AppBar.title;
  // the avatar initials are not a title.
  final initials = inside(
    find.byType(BeaconInvolvedPeopleFacePile),
    find.byType(Text),
  ).evaluate().toSet();
  final text = find
      .descendant(
        of: titleSlot,
        matching: find.byType(Text),
        matchRoot: true,
      )
      .evaluate();
  expect(
    text.where((element) => !initials.contains(element)),
    isEmpty,
    reason: 'The Request toolbar must not display any title text.',
  );
}

void expectRequestTabs({required bool split}) {
  final tabs = find.byType(BeaconSurfaceTabs);
  expect(tabs, findsOneWidget);
  for (final id in [TestIds.beaconTabNow, TestIds.beaconTabPeople]) {
    expect(inside(tabs, find.byKey(TestIds.key(id))), findsOneWidget);
  }
  expect(
    inside(tabs, find.byKey(TestIds.key(TestIds.beaconTabRoom))),
    split ? findsNothing : findsOneWidget,
  );
}
