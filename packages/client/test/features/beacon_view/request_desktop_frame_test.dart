// Owner 2026-12-27, design round 2 item A: a wide Request keeps the labelled
// rail.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';

import 'beacon_view_screen_harness.dart';

Future<void> _open(
  WidgetTester tester,
  Size size,
) async {
  await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: const Locale('ru'),
    beaconState: beaconViewHarnessAuthorState(),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: 'now',
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('the rail keeps its labels beside an open Request', (
    tester,
  ) async {
    await _open(tester, const Size(1440, 900));
    final rail = find.byType(NavigationRail);
    expect(tester.widget<NavigationRail>(rail).extended, isTrue);
    expect(tester.getSize(rail).width, 220);
  });
}
