import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_plan/domain/use_case/beacon_plan_case.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_history_cubit.dart';
import 'package:tentura/features/beacon_plan/ui/screen/plan_history_screen.dart';
import 'package:tentura/features/beacon_plan/ui/util/plan_presenter.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'beacon_plan_test_support.dart';

void main() {
  testWidgets('a previewed step without a time shows its person, no dash', (
    tester,
  ) async {
    final plan = BeaconPlan.decode(planJson());
    final repo = FakeBeaconPlanRepository(plan)
      ..revisionsBySeq[4] = plan.snapshot
      ..page = PlanRevisionPage(
        items: [
          PlanRevisionEntry(
            seq: 4,
            kind: PlanRevisionKind.edited,
            createdAt: DateTime.utc(2026, 10, 12, 7, 10),
            actorId: 'U2',
          ),
        ],
      );
    final cubit = PlanHistoryCubit(beaconId: 'B1', planCase: planCaseFor(repo));
    addTearDown(() => tester.runAsync(cubit.close));
    await tester.runAsync(cubit.load);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: BlocProvider.value(
            value: cubit,
            child: PlanHistoryScreen(
              plan: plan,
              people: PlanPeople(
                admitted: const [
                  Profile(id: 'U2', displayName: 'Olga'),
                  Profile(id: 'ME', displayName: 'Ivan'),
                ],
              ),
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(PlanHistoryScreen.entryKey(4)));
    await tester.pumpAndSettle();

    String subtitleOf(String step) =>
        (tester.widget<ListTile>(find.widgetWithText(ListTile, step)).subtitle!
                as Text)
            .data!;
    final l10n = lookupL10n(const Locale('en'));
    expect(subtitleOf('Return the cart'), l10n.planNoAssignee);
    expect(subtitleOf('Bring boards'), matches(RegExp(r'^\d.*–.* · Ivan$')));
  });
}
