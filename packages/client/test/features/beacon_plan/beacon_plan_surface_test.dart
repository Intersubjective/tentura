@Timeout(Duration(minutes: 2))
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_plan/domain/entity/beacon_plan.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_cubit.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_page.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_surface.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_step_row.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_step_sheet.dart';
import 'package:tentura/ui/beacon/beacon_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'beacon_plan_test_support.dart';

final _now = DateTime.utc(2026, 10, 12, 10, 20);

const _people = [
  Profile(id: 'U2', displayName: 'Olga'),
  Profile(id: 'ME', displayName: 'Ivan'),
];

Future<PlanCubit> _pump(
  WidgetTester tester,
  FakeBeaconPlanRepository repo, {
  Locale locale = const Locale('en'),
  String? initialStepId,
  PlanCantMakeChatCallback? onCantMakeChat,
  void Function(BeaconPlanPage page, {int? revision})? openPlanPage,
}) async {
  final cubit = PlanCubit(
    beaconId: 'B1',
    viewerId: 'ME',
    planCase: planCaseFor(repo),
    clock: () => _now,
  );
  await tester.runAsync(cubit.load);
  final view = BeaconPlanView(
    admitted: _people,
    planCase: planCaseFor(repo),
    clock: () => _now,
    initialStepId: initialStepId,
    onCantMakeChat: onCantMakeChat,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: BlocProvider.value(
          value: cubit,
          child: openPlanPage == null
              ? view
              : BeaconPlanPageScope(open: openPlanPage, child: view),
        ),
      ),
    ),
  );
  await tester.pump();
  return cubit;
}

void main() {
  testWidgets('the keyed plan filter offers assignees and filters steps', (
    tester,
  ) async {
    final repo = FakeBeaconPlanRepository(
      BeaconPlan.decode(planJson()).withSteps([
        ...BeaconPlan.decode(planJson()).steps,
        const PlanStep(id: 'PS000000000005', title: 'Lunch', assigneeId: 'U2'),
        const PlanStep(id: 'PS000000000006', title: 'Photos', assigneeId: 'U2'),
      ]),
    );
    final cubit = await _pump(tester, repo);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(cubit.close);
    });
    final trigger = find.byKey(BeaconPlanView.personFilterKey);
    final copy = L10n.of(tester.element(trigger))!;
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    Finder entry(String label) => find.descendant(
      of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      matching: find.text(label),
    );
    for (final label in [
      copy.planFilterAll,
      'Ivan',
      'Olga',
      copy.planFilterUnassigned,
    ]) {
      expect(entry(label), findsOneWidget);
    }
    await tester.tap(entry('Ivan'));
    await tester.pumpAndSettle();
    expect(cubit.state.filter, const PlanFilter.person('ME'));
    expect(find.text('Photos'), findsNothing);
    expect(find.text('Bring boards'), findsOneWidget);
    expect(trigger, findsOneWidget);
  });

  testWidgets('renders steps, now line, assignees and markers', (tester) async {
    final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
    final cubit = await _pump(tester, repo);

    expect(find.text('Buy screws'), findsOneWidget);
    expect(find.text('Bring boards'), findsOneWidget);
    expect(find.text('Return the cart'), findsOneWidget);
    expect(find.byKey(PlanNowLine.lineKey), findsOneWidget);
    expect(find.text('no assignee'), findsOneWidget);
    // Editors see the pending confirmation of the assignee.
    expect(find.text('awaiting confirmation: Ivan'), findsOneWidget);
    expect(find.textContaining('Plan · 1/4'), findsOneWidget);
    expect(find.byKey(BeaconPlanView.editKey), findsOneWidget);
    expect(find.byKey(BeaconPlanView.historyKey), findsOneWidget);
    expect(find.byKey(BeaconPlanView.ackKey), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets('Mine filter dims neighbours and hides the rest', (
    tester,
  ) async {
    final repo = FakeBeaconPlanRepository(
      BeaconPlan.decode(planJson()).withSteps([
        ...BeaconPlan.decode(planJson()).steps,
        const PlanStep(id: 'PS000000000005', title: 'Lunch', assigneeId: 'U2'),
        const PlanStep(id: 'PS000000000006', title: 'Photos', assigneeId: 'U2'),
      ]),
    );
    final cubit = await _pump(tester, repo);
    expect(find.text('Photos'), findsOneWidget);

    await tester.tap(find.byKey(BeaconPlanView.mineKey));
    await tester.pump();
    expect(cubit.state.filter, const PlanFilter.mine());
    expect(find.text('Photos'), findsNothing);
    expect(find.text('Bring boards'), findsOneWidget);
    // Neighbour of my step stays, dimmed.
    expect(
      find.ancestor(
        of: find.text('Buy screws'),
        matching: find.byType(Opacity),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  // #448: the controls Row (filter, Mine, History, Edit) overflowed at
  // phone widths once the filter showed a longer label.
  testWidgets('plan controls fit a 320px pane without overflow', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
    final cubit = await _pump(tester, repo);

    cubit.setFilter(const PlanFilter.unassigned());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(BeaconPlanView.historyKey), findsOneWidget);
    expect(find.byKey(BeaconPlanView.editKey), findsOneWidget);
    final right = tester.getTopRight(find.byKey(BeaconPlanView.editKey)).dx;
    expect(right, lessThanOrEqualTo(320));

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  // A phone gives the task the width: the time leads its line and the person
  // stands below; a wider pane keeps the time in a column of its own.
  for (final (name, size, compact) in [
    ('phone', kPhoneSurface, true),
    ('wide', const Size(1000, 800), false),
  ]) {
    testWidgets('a $name plan row places the assignee and keeps the time', (
      tester,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final cubit = await _pump(
        tester,
        FakeBeaconPlanRepository(BeaconPlan.decode(planJson())),
      );
      expect(tester.takeException(), isNull);
      final row = find.byKey(PlanStepRow.keyFor('PS000000000002'));
      final title = tester.getRect(
        find.descendant(of: row, matching: find.text('Bring boards')),
      );
      final avatar = tester.getRect(
        find.descendant(of: row, matching: find.byType(TenturaAvatar)),
      );
      // Both ends of the range stand in the time column, one under the other.
      final range = find.descendant(
        of: row,
        matching: find.textContaining(RegExp(r'^\d+:00.*\n–\d+:30')),
      );
      expect(range, findsOneWidget);
      expect(tester.getRect(range).right, lessThanOrEqualTo(title.left));
      if (compact) {
        expect(avatar.top, greaterThanOrEqualTo(title.bottom));
        expect(avatar.left, lessThan(title.left));
        // A task without a time starts where the timed ones do.
        final untimed = find.byKey(PlanStepRow.keyFor('PS000000000004'));
        expect(
          tester
              .getTopLeft(
                find.descendant(
                  of: untimed,
                  matching: find.text('Return the cart'),
                ),
              )
              .dx,
          moreOrLessEquals(title.left, epsilon: 0.5),
        );
      } else {
        expect(avatar.right, lessThanOrEqualTo(title.left));
        expect(avatar.top, lessThan(title.bottom));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(cubit.close);
    });
  }

  testWidgets('tick box ticks optimistically', (tester) async {
    final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
    final cubit = await _pump(tester, repo);

    final row = find.byKey(PlanStepRow.keyFor('PS000000000003'));
    await tester.tap(find.descendant(of: row, matching: find.byType(Checkbox)));
    await tester.pump();
    expect(repo.setDoneCalls, [('PS000000000003', true)]);
    expect(cubit.state.plan!.stepById('PS000000000003')!.isDone, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets('pending changes card with Got it', (tester) async {
    final repo = FakeBeaconPlanRepository(
      BeaconPlan.decode(
        planJson(
          viewerPending: {
            'fromSeq': 3,
            'headSeq': 4,
            'changes': [
              {
                'op': 'reassigned',
                'stepId': 'PS000000000002',
                'title': 'Bring boards',
                'toAssigneeId': 'ME',
                'seq': 3,
              },
            ],
            'actorIds': ['U2'],
          },
        ),
      ),
    );
    final cubit = await _pump(tester, repo);

    expect(find.text('Your steps changed'), findsOneWidget);
    expect(
      find.textContaining('«Bring boards» assigned to you'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(BeaconPlanView.ackKey));
    await tester.pump();
    expect(repo.ackCalls, [4]);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets('empty plan shows the empty state (ru)', (tester) async {
    final repo = FakeBeaconPlanRepository(
      const BeaconPlan(beaconId: 'B1', editable: true, tickable: true),
    );
    final cubit = await _pump(tester, repo, locale: const Locale('ru'));

    expect(find.byKey(BeaconPlanView.emptyKey), findsOneWidget);
    expect(find.text('Плана пока нет.'), findsOneWidget);
    expect(find.text('Составить план'), findsOneWidget);
    expect(find.text('История плана ›'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets('Empty plan offers History as the shared secondary action', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    final openedPages = <BeaconPlanPage>[];
    final cubit = await _pump(
      tester,
      FakeBeaconPlanRepository(
        const BeaconPlan(
          beaconId: 'B1',
          editable: true,
          tickable: true,
          revisionSeq: 1,
        ),
      ),
      locale: locale,
      openPlanPage: (page, {revision}) => openedPages.add(page),
    );
    addTearDown(cubit.close);

    final empty = find.byType(TenturaEmptyState);
    expect(empty, findsOneWidget);
    expect(
      find.descendant(of: empty, matching: find.text(l10n.planEmptyTitle)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: empty, matching: find.text(l10n.planEmptyCta)),
      findsOneWidget,
    );
    final history = find.widgetWithText(
      TenturaTextAction,
      l10n.planEmptyHistoryLink,
    );
    expect(history, findsOneWidget);
    await tester.tap(history);
    expect(openedPages, [BeaconPlanPage.history]);
    expect(tester.takeException(), isNull);
    expect(find.descendant(of: empty, matching: history), findsOneWidget);
  });

  test('Plan tab sits after Now; split hides only Chat', () {
    expect(beaconVisibleSurfaces(isSplit: false, hasPlan: true), [
      BeaconSurface.now,
      BeaconSurface.plan,
      BeaconSurface.room,
      BeaconSurface.people,
    ]);
    expect(beaconVisibleSurfaces(isSplit: true, hasPlan: true), [
      BeaconSurface.now,
      BeaconSurface.plan,
      BeaconSurface.people,
    ]);
    expect(beaconViewSurfaceForTab('plan'), BeaconSurface.plan);
    expect(beaconSurfaceViewTab(BeaconSurface.plan), 'plan');
  });

  testWidgets('deep link step= opens that step card once (#220)', (
    tester,
  ) async {
    final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
    final cubit = await _pump(tester, repo, initialStepId: 'PS000000000003');
    await tester.pumpAndSettle();

    expect(find.byType(PlanStepSheet), findsOneWidget);
    expect(find.text('Step 3 of 4'), findsOneWidget);

    // A refetch does not open it again.
    Navigator.of(tester.element(find.byType(PlanStepSheet))).pop();
    await tester.pumpAndSettle();
    await tester.runAsync(cubit.refresh);
    await tester.pumpAndSettle();
    expect(find.byType(PlanStepSheet), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets('an unknown step= opens nothing', (tester) async {
    final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
    final cubit = await _pump(tester, repo, initialStepId: 'PSgone');
    await tester.pumpAndSettle();
    expect(find.byType(PlanStepSheet), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cubit.close);
  });

  testWidgets(
    "Can't make it → Write in the discussion hands the step over and "
    'records nothing yet',
    (tester) async {
      final repo = FakeBeaconPlanRepository(BeaconPlan.decode(planJson()));
      final chats = <PlanStep>[];
      final cubit = await _pump(
        tester,
        repo,
        initialStepId: 'PS000000000003',
        onCantMakeChat: chats.add,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text("Can't make it"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write in the discussion'));
      await tester.pumpAndSettle();

      expect(chats.map((s) => s.id), ['PS000000000003']);
      expect(repo.cantMakeCalls, isEmpty);
      // Both sheets are gone: the person is on the way to the discussion.
      expect(find.byType(PlanStepSheet), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(cubit.close);
    },
  );

  group('the time column (owner 2026-12-27)', () {
    const untimed = [
      PlanStep(id: 'PS000000000007', title: 'Lunch', assigneeId: 'U2'),
      PlanStep(id: 'PS000000000008', title: 'Photos', assigneeId: 'ME'),
      PlanStep(id: 'PS000000000009', title: 'Thank people'),
    ];
    final timed = [
      ...BeaconPlan.decode(planJson()).steps,
      PlanStep(
        id: 'PS000000000010',
        title: 'Clean up',
        assigneeId: 'U2',
        endAt: _now.add(const Duration(hours: 2)),
      ),
    ];

    Future<void> pumpSteps(
      WidgetTester tester,
      List<PlanStep> steps,
      Size size,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = FakeBeaconPlanRepository(
        BeaconPlan.decode(planJson()).withSteps(steps),
      );
      final cubit = await _pump(tester, repo, locale: const Locale('ru'));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(cubit.close);
      });
      expect(tester.takeException(), isNull);
    }

    Finder inRow(PlanStep step, Finder what) => find.descendant(
      of: find.byKey(PlanStepRow.keyFor(step.id)),
      matching: what,
    );

    /// Where the row's content starts: its checkbox and the usual gap.
    double contentLeft(WidgetTester tester, PlanStep step) =>
        tester.getRect(inRow(step, find.byType(Checkbox))).right +
        tester.element(find.byType(PlanStepRow).first).tt.tightGap;

    for (final size in const [
      Size(375, 1600),
      Size(440, 1600),
      Size(1000, 1600),
    ]) {
      final width = size.width.toInt();

      testWidgets('no step has a time at $width: no dash, no empty column', (
        tester,
      ) async {
        await pumpSteps(tester, untimed, size);
        for (final step in untimed) {
          expect(inRow(step, find.text('—')), findsNothing);
          final title = tester.getRect(inRow(step, find.text(step.title)));
          final person = tester.getRect(
            inRow(
              step,
              step.assigneeId == null
                  ? find.byIcon(Icons.person_off_outlined)
                  : find.byType(TenturaAvatar),
            ),
          );
          expect(
            size.width < 600 ? title.left : person.left,
            moreOrLessEquals(contentLeft(tester, step)),
          );
        }
      });

      testWidgets('some steps have a time at $width: every title in one line', (
        tester,
      ) async {
        await pumpSteps(tester, timed, size);
        expect(find.text('—'), findsNothing);
        final lefts = [
          for (final step in timed)
            tester.getRect(inRow(step, find.text(step.title))).left,
        ];
        for (final left in lefts) {
          expect(left, moreOrLessEquals(lefts.first));
        }
        expect(lefts.first, greaterThan(contentLeft(tester, timed.first)));
        expect(find.bySemanticsLabel(RegExp('без времени')), findsWidgets);
      });
    }
  });
}
