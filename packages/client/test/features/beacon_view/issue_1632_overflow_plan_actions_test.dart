@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_plan/domain/entity/beacon_plan.dart';
import 'package:flutter/material.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../beacon_plan/beacon_plan_test_support.dart';
import 'beacon_view_screen_harness.dart';

/// #1632: overflow «Add plan» and «Update plan…» are mutually exclusive.

BeaconPlan _emptyPlan({bool editable = true}) => BeaconPlan(
  beaconId: kBeaconViewHarnessBeaconId,
  editable: editable,
  tickable: editable,
);

BeaconPlan _planWithSteps() {
  final json = jsonDecode(planJson()) as Map<String, Object?>;
  json['beaconId'] = kBeaconViewHarnessBeaconId;
  return BeaconPlan.decode(jsonEncode(json));
}

Future<void> _openOverflow(WidgetTester tester) async {
  await tester.tap(find.byKey(TestIds.key(TestIds.beaconOverflowMenu)).first);
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpWithPlan(
  WidgetTester tester, {
  required BeaconPlan plan,
  String? viewTab = kBeaconViewTabThreads,
}) async {
  await pumpBeaconViewHarness(
    tester,
    size: kBeaconViewHarnessCompact,
    beaconState: beaconViewHarnessAuthorState(),
    threadsState: beaconViewHarnessThreadsState(),
    plan: plan,
    viewTab: viewTab,
  );
  for (var i = 0; i < 24; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const locale = Locale('en');
  late L10n l10n;

  setUp(() async {
    l10n = lookupL10n(locale);
    await registerBeaconViewHarnessGetIt();
  });

  tearDown(unregisterBeaconViewHarnessGetIt);

  group('#1632 overflow plan actions', () {
    testWidgets('empty plan shows Add plan only on Now tab', (tester) async {
      await _pumpWithPlan(
        tester,
        plan: _emptyPlan(),
        viewTab: kBeaconViewTabNow,
      );

      await _openOverflow(tester);
      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowAddPlan)),
        findsOneWidget,
      );
      expect(find.text(l10n.beaconOverflowAddPlan), findsOneWidget);
      expect(find.text(l10n.beaconRoomActionUpdatePlan), findsNothing);
    });

    testWidgets('plan with steps shows Update plan only on Chat tab', (
      tester,
    ) async {
      await _pumpWithPlan(tester, plan: _planWithSteps());

      await _openOverflow(tester);
      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowAddPlan)),
        findsNothing,
      );
      expect(find.text(l10n.beaconOverflowAddPlan), findsNothing);
      expect(find.text(l10n.beaconRoomActionUpdatePlan), findsOneWidget);
    });

    testWidgets('viewer who cannot edit the plan sees neither action', (
      tester,
    ) async {
      await _pumpWithPlan(tester, plan: _emptyPlan(editable: false));

      await _openOverflow(tester);
      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowAddPlan)),
        findsNothing,
      );
      expect(find.text(l10n.beaconOverflowAddPlan), findsNothing);
      expect(find.text(l10n.beaconRoomActionUpdatePlan), findsNothing);
    });
  });
}
