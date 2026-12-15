import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import '../../support/a11y_focus.dart';
import '../../support/fake_app_navigator.dart';
import 'beacon_view_screen_harness.dart';

class _NextStepRepository extends FakeBeaconThreadsRepository {
  _NextStepRepository(String userId) : super(userId: userId);
  final writes = <({String id, String text, int baseRevision})>[];

  @override
  Future<BeaconRoomState> updateRoomNowLine({
    required String beaconId,
    required String text,
    required int baseRevision,
  }) async {
    writes.add((id: beaconId, text: text, baseRevision: baseRevision));
    return BeaconRoomState(
      beaconId: beaconId,
      currentLine: text,
      currentLineRevision: baseRevision + 1,
      updatedAt: kBeaconViewHarnessNow,
    );
  }
}

Future<void> _tabTo(
  WidgetTester tester,
  SemanticsNode node,
  String label,
) async {
  bool focused() =>
      focusedSemanticsNodes().any((focused) => focused.id == node.id);
  for (var i = 0; i < 40 && !focused(); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(focused(), isTrue, reason: 'Tab must reach the named $label control');
}

void overviewNamedActionsScenario({bool keyboard = false}) {
  group('Named Overview actions', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    testWidgets(
      'child creation and next-step editing each expose one actionable semantics node',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(390, 1100);
          addTearDown(tester.view.reset);
          final navigator = registerFakeAppNavigator();
          final author = beaconViewHarnessAuthorState();
          final state = author.copyWith(
            beaconRoomCue: BeaconRoomState(
              beaconId: author.beacon.id,
              updatedAt: kBeaconViewHarnessNow,
              currentLine: 'Call the venue',
              currentLineRevision: 7,
            ),
          );
          final room = _NextStepRepository(state.myProfile.id);
          final refreshed = <(String?, int?)>[];
          final hierarchy = createBeaconViewHarnessHierarchyCubit(
            state.beacon.id,
            capabilities: const BeaconHierarchyCapabilities(
              canListChildren: true,
              canCreateChild: true,
            ),
          );
          addTearDown(hierarchy.close);
          final harness = await pumpBeaconViewHarness(
            tester,
            size: const Size(390, 1100),
            beaconState: state,
            threadsState: beaconViewHarnessThreadsState(),
            hierarchyCubit: hierarchy,
            roomRepo: room,
            onNextStepSaved: (text, revision) =>
                refreshed.add((text, revision)),
          );
          addTearDown(harness.beaconViewCubit.close);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(hierarchy.state.canListChildren, isTrue);
          final create = find.bySemanticsLabel('Create child request');
          final edit = find.bySemanticsLabel('Edit next step');
          expect(
            {
              'create': create.evaluate().length,
              'edit': edit.evaluate().length,
            },
            {'create': 1, 'edit': 1},
          );
          Future<void> activate(Finder action, String label) async {
            final node = tester.getSemantics(action);
            expect(
              node.getSemanticsData().hasAction(SemanticsAction.tap),
              isTrue,
              reason: '$label must be actionable on the node that names it',
            );
            if (keyboard) {
              await _tabTo(tester, node, label);
              await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            } else {
              node.owner!.performAction(node.id, SemanticsAction.tap);
            }
            await tester.pumpAndSettle();
          }

          await activate(create, 'Create child request');
          expect(navigator.named('createBeacon'), [
            NavIntent('createBeacon', {'parentBeaconId': state.beacon.id}),
          ]);
          await activate(edit, 'Edit next step');
          expect(find.byType(TenturaSheetHeader), findsOneWidget);
          expect(
            tester
                .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
                .title,
            'Next step',
          );
          final input = find.byType(TextField);
          expect(
            tester.widget<TextField>(input).controller?.text,
            'Call the venue',
          );
          expect(room.writes, isEmpty);
          expect(refreshed, isEmpty);
          await tester.enterText(input, 'Book the main hall');
          await tester.pump();
          final save = MaterialLocalizations.of(
            tester.element(input),
          ).saveButtonLabel;
          await tester.tap(find.widgetWithText(FilledButton, save));
          await tester.pumpAndSettle();
          expect(room.writes, [
            (id: state.beacon.id, text: 'Book the main hall', baseRevision: 7),
          ]);
          expect(
            refreshed,
            [('Book the main hall', 8)],
            reason:
                'The Request cubit receives the saved line and its new revision',
          );
          expect(find.byType(TenturaSheetHeader), findsNothing);
        } finally {
          semantics.dispose();
        }
      },
    );
    if (keyboard) {
      testWidgets(
        'Tab focuses the single Forward control in Reach, outside the action rail',
        (tester) async {
          final handle = tester.ensureSemantics();
          try {
            const size = Size(390, 1100);
            tester.view
              ..physicalSize = size
              ..devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final author = beaconViewHarnessAuthorState();
            final harness = await pumpBeaconViewHarness(
              tester,
              size: size,
              beaconState: author.copyWith(
                beacon: author.beacon.copyWith(viewerCanForward: true),
                forwardsLoad: ForwardsLoad.loaded,
              ),
              threadsState: beaconViewHarnessThreadsState(),
            );
            addTearDown(harness.beaconViewCubit.close);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final forward = find.text('Forward');
            expect(forward, findsOneWidget);
            final row = find.ancestor(
              of: find.text('Reach'),
              matching: find.byType(TenturaListRow),
            );
            expect(find.descendant(of: row, matching: forward), findsOneWidget);
            expect(
              find.descendant(
                of: find.byType(BeaconOperationalHeaderCard),
                matching: forward,
              ),
              findsNothing,
            );
            final named = find.bySemanticsLabel('Forward');
            expect(named, findsOneWidget);
            await _tabTo(tester, tester.getSemantics(named), 'Forward');
          } finally {
            handle.dispose();
          }
        },
      );
    }
  });
}
