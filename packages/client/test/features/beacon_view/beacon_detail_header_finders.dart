import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/test_ids.dart';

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

/// Wide window: the one place with the Request's [title] and status is the
/// toolbar.
void expectToolbarNamesRequest(String title) {
  final toolbar = inside(
    find.byType(TenturaTopBar),
    find.byType(BeaconViewToolbarTitle),
  );
  expect(find.text(title), findsOneWidget);
  expect(inside(toolbar, find.text(title).hitTestable()), findsOneWidget);
  expect(requestStatusPill, findsOneWidget);
  expect(inside(toolbar, requestStatusPill.hitTestable()), findsOneWidget);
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
