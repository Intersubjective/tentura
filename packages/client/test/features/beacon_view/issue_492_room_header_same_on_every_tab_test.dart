import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';

Future<void> _pumpCompact(WidgetTester tester) => pumpBeaconViewHarness(
  tester,
  size: kBeaconViewHarnessCompact,
  beaconState: beaconViewHarnessAuthorState(),
  threadsState: beaconViewHarnessThreadsState(),
);

void _expectHeader() {
  final title = find.text(beaconViewHarnessAuthorState().beacon.title);
  expect(requestDetailHeader, findsOneWidget);
  expect(title, findsOneWidget);
  expect(inside(requestDetailHeader, title), findsOneWidget);
  final pill = inside(requestDetailHeader, find.byType(TenturaStatusPill));
  expect(pill, findsOneWidget);
  expect(inside(pill, find.text('Looking for helpers')), findsOneWidget);
  expect(inside(find.byType(TenturaTopBar), title), findsNothing);
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'Mobile Discussion keeps the Request title and lifecycle status in the body',
    (tester) async {
      await _pumpCompact(tester);
      await tapBeaconChatTabAndWaitForRoom(tester);
      _expectHeader();
    },
  );

  testWidgets(
    'Mobile tab changes keep one Request title and lifecycle status in the body',
    (tester) async {
      await _pumpCompact(tester);
      _expectHeader();
      await tapBeaconChatTabAndWaitForRoom(tester);
      _expectHeader();
      await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
      await tester.pumpAndSettle();
      expect(find.byType(ThreadDetail), findsNothing);
      _expectHeader();
      await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabNow)));
      await tester.pumpAndSettle();
      _expectHeader();
    },
  );
}
