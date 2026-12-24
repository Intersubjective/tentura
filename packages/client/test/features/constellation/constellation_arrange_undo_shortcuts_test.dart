import '../../support/phone_surface.dart';
import 'fixtures/field_layout_recovery_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart'
    show ConstellationViewMode;
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/field_toolbar_checks.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/field_arrangement_keys.dart';
import 'fixtures/field_back_harness.dart';
import 'fixtures/field_selection_home.dart';

/// Ctrl/Cmd+Z undoes and Ctrl/Cmd+Shift+Z redoes the last arrangement action
/// on the Field when the Arrange gate is on.

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey modifier, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(modifier);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

/// The user drags person one to (9, 9) and the write settles.
Future<void> _dragPersonOne(
  WidgetTester tester,
  ArrangeHarness harness,
) async {
  harness.placement.place(
    parent: arrangePersonOne,
    position: arrangePosition(9, 9),
    companions: const [],
  );
  await tester.pumpAndSettle();
  expect(harness.anchors.applies, hasLength(1));
}

void main() {
  for (final (platform, key) in [
    (TargetPlatform.linux, LogicalKeyboardKey.control),
    (TargetPlatform.macOS, LogicalKeyboardKey.meta),
  ]) {
    testWidgets(
      'Recovery Reset is reversible and search undo and redo only edit text (widget events)',
      (tester) async {
        await usePhoneSurface(tester);
        final pins = {
          arrangePersonOne: arrangePosition(0.65, -0.5),
          arrangePersonTwo: arrangePosition(0.9, 0.5),
          arrangePersonThree: arrangePosition(0.4, -1.3),
        };
        final h = await arrangeHarness(initial: pins);
        final (:selection, tabs: _) = await mountFieldHome(
          tester,
          cubit: h.cubit,
        );
        final copy = fieldLayoutCopy(tester);
        h.cubit.dismissFieldHoldHint();
        await tester.pumpAndSettle();
        await openLayoutRecovery(tester);
        await tapLayoutControl(
          tester,
          find.text(copy.constellationResetPositions),
        );
        expect(h.anchors.resets, hasLength(1));
        expect(h.anchors.anchors, isEmpty);
        await tapLayoutControl(tester, arrangementUndo);
        expect(h.anchors.anchors, pins);
        await tapLayoutControl(tester, arrangementRedo);
        expect(h.anchors.anchors, isEmpty);
        await tapLayoutControl(tester, fieldExit);
        expect(selection.state.arranging, isFalse);
        expect(selection.state.isEmpty, isTrue);
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pumpAndSettle();
        await _press(tester, key);
        expect(h.anchors.anchors, pins);
        await _press(tester, key, shift: true);
        expect(h.anchors.anchors, isEmpty);

        final history = h.placement.history;
        expect(history.length, 1);
        final next = history.nextUndo;
        final restores = h.anchors.restores.length;
        Future<void> checkTextOnly(Finder input) async {
          final text = tester.widget<EditableText>(input);
          expect(text.focusNode.hasFocus, isTrue);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.enterText(input, 'a');
          await tester.pump(const Duration(milliseconds: 600));
          expect(text.controller.text, 'a');
          for (final redo in [false, true]) {
            await _press(tester, key, shift: redo);
            expect(text.controller.text, redo ? 'a' : '');
            expect(history.length, 1);
            expect(history.nextUndo, same(next));
            expect(h.anchors.anchors, isEmpty);
            expect(h.anchors.restores, hasLength(restores));
          }
        }

        await openFieldSearch(tester);
        await checkTextOnly(fieldSearchInput);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        h.cubit.setViewMode(ConstellationViewMode.text);
        await tester.pumpAndSettle();
        final listSearch = find.byKey(const Key('constellation.text.search'));
        await tapLayoutControl(tester, listSearch);
        await checkTextOnly(
          find.descendant(of: listSearch, matching: find.byType(EditableText)),
        );
        h.cubit.setViewMode(ConstellationViewMode.map);
        await tester.pumpAndSettle();
        // A keyboard round trip through both searches must leave the empty
        // selection able to reach the new menu as before.
        await openAutomaticLayoutActions(tester);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final (name, modifier) in [
    ('Ctrl', LogicalKeyboardKey.control),
    ('Cmd', LogicalKeyboardKey.meta),
  ]) {
    group('$name+Z on the Field', () {
      testWidgets(
        'search undo leaves the drag for the map on a compact Russian screen',
        (tester) async {
          const phone = Size(320, 568);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = phone;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final platform = tester.binding.platformDispatcher
            ..textScaleFactorTestValue = 2;
          addTearDown(platform.clearTextScaleFactorTestValue);
          final anchors = {
            arrangePersonOne: arrangePosition(0.65, -0.5),
            arrangePersonTwo: arrangePosition(0.9, 0.5),
            arrangePersonThree: arrangePosition(0.4, -1.3),
          };
          final h = await arrangeHarness(initial: anchors);
          final (:tabs, :selection) = await mountFieldHome(
            tester,
            cubit: h.cubit,
          );
          expect(
            tabs.activeIndex,
            HomeTabSpec.forTab(HomeTab.constellation).index,
          );
          final context = tester.element(find.byType(ConstellationBody));
          expect(MediaQuery.sizeOf(context), phone);
          expect(Localizations.localeOf(context).languageCode, 'ru');
          expect(MediaQuery.textScalerOf(context).scale(10), 20);
          h.cubit.dismissFieldHoldHint();
          await tester.pumpAndSettle();
          await tester.tap(fieldArrange);
          await tester.pumpAndSettle();
          expect(selection.state.arranging, isTrue);
          await tester.tap(
            find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
          );
          await tester.pumpAndSettle();
          final initial = fieldPositions(h.cubit);
          expect(initial, isNotEmpty);
          await dragFieldPerson(tester, arrangePersonTwo.graphNodeId);
          final moved = fieldPositions(h.cubit);
          expect(moved, isNot(initial));
          final history = h.placement.history;
          expect(history.length, 1);
          final original = history.nextUndo;
          await tester.tap(fieldExit);
          await tester.pumpAndSettle();
          await openFieldSearch(tester);
          await typeFieldQuery(tester);
          await _press(tester, modifier);
          expect(fieldPositions(h.cubit), moved);
          expect(history.length, 1);
          expect(history.nextUndo, same(original));
          expect(
            tester.widget<EditableText>(fieldSearchInput).controller.text,
            isEmpty,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(fieldSearchInput, findsNothing);
          await tester.tap(find.byType(InteractiveViewer));
          await tester.pumpAndSettle();
          await _press(tester, modifier);
          expect(history.length, 0);
          expect(h.anchors.anchors, anchors);
          expect(fieldPositions(h.cubit), initial);
          await tester.tap(fieldArrange);
          await tester.pumpAndSettle();
          await openFieldSearch(tester, fromMore: true);
          await typeFieldQuery(tester);
          await _press(tester, modifier);
          expect(
            tester.widget<EditableText>(fieldSearchInput).controller.text,
            isEmpty,
          );
          expect(fieldPositions(h.cubit), initial);
          expect(h.cubit.canRedoArrangement, isTrue);
        },
        variant: TargetPlatformVariant.only(
          name == 'Cmd' ? TargetPlatform.macOS : TargetPlatform.linux,
        ),
      );
      testWidgets(
        'List undo and redo edit only the query, which survives Map',
        (
          tester,
        ) async {
          final harness = await arrangeHarness();
          final cubit = harness.cubit;
          await pumpArrangeBody(tester, cubit, arrangeV2Enabled: true);
          await _dragPersonOne(tester, harness);
          expect(cubit.canUndoArrangement, isTrue);
          expect(cubit.canRedoArrangement, isFalse);
          final history = harness.placement.history;
          final entry = history.nextUndo;
          final moved = fieldPositions(cubit);
          final anchors = {...harness.anchors.anchors};
          void expectArrangementUntouched() {
            expect(fieldPositions(cubit), moved);
            expect(harness.anchors.anchors, anchors);
            expect(harness.anchors.applies, hasLength(1));
            expect(history.length, 1);
            expect(history.nextUndo, same(entry));
            expect(cubit.canRedoArrangement, isFalse);
          }

          cubit.setViewMode(ConstellationViewMode.text);
          await tester.pumpAndSettle();
          final search = find.byKey(const Key('constellation.text.search'));
          String query() => tester.widget<SearchBar>(search).controller!.text;
          // Flush the initial caret entry separately from the first edit:
          // Flutter coalesces changes within a 500 ms undo window.
          await tester.tap(search);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 600));
          await tester.enterText(search, 'one');
          await tester.pump(const Duration(milliseconds: 600));
          expect(query(), 'one');

          await _press(tester, modifier);
          expect(query(), isEmpty);
          expectArrangementUntouched();
          await _press(tester, modifier, shift: true);
          expect(query(), 'one');
          expectArrangementUntouched();

          cubit.setViewMode(ConstellationViewMode.map);
          await tester.pumpAndSettle();
          expect(search, findsNothing);
          cubit.setViewMode(ConstellationViewMode.text);
          await tester.pumpAndSettle();
          expect(query(), 'one');
          expectArrangementUntouched();
        },
        variant: TargetPlatformVariant.only(
          name == 'Cmd' ? TargetPlatform.macOS : TargetPlatform.linux,
        ),
      );

      testWidgets('Nested Field Back survives undo and redo', (
        tester,
      ) async {
        final h = await arrangeHarness();
        final (:tabs, :selection) = await mountFieldHome(
          tester,
          cubit: h.cubit,
          homeIndex: HomeTabSpec.forTab(HomeTab.work).index,
        );
        final browser = FieldBrowser(tester, selection);
        selection.enterArranging();
        await tester.pumpAndSettle();
        await _dragPersonOne(tester, h);
        for (final redo in [false, true]) {
          await pressFieldHistoryShortcut(tester, modifier, redo: redo);
          await tester.pumpAndSettle();
          expect(h.anchors.applies, hasLength(redo ? 3 : 2));
          expect(
            h.anchors.anchors[arrangePersonOne],
            redo
                ? arrangePosition(9, 9)
                : arrangeInitialAnchors()[arrangePersonOne],
          );
          expect(browser.calls, ['push']);
          expect(browser.sync.backInvocationCount, 0);
        }
        await expectPreviewBackSteps(
          tester,
          h,
          tabs,
          selection,
          browser: browser,
        );
      });

      testWidgets('undoes the last drag', (tester) async {
        final harness = await arrangeHarness();
        await pumpArrangeBody(tester, harness.cubit, arrangeV2Enabled: true);
        await _dragPersonOne(tester, harness);

        await _press(tester, modifier);

        expect(harness.anchors.applies, hasLength(2));
        expect(
          harness.anchors.anchors[arrangePersonOne],
          arrangeInitialAnchors()[arrangePersonOne],
        );
      });

      testWidgets('with Shift redoes the undone drag', (tester) async {
        final harness = await arrangeHarness();
        await pumpArrangeBody(tester, harness.cubit, arrangeV2Enabled: true);
        await _dragPersonOne(tester, harness);
        await _press(tester, modifier);

        await _press(tester, modifier, shift: true);

        expect(harness.anchors.applies, hasLength(3));
        expect(
          harness.anchors.anchors[arrangePersonOne],
          arrangePosition(9, 9),
        );
      });

      testWidgets('undoes a reset and Shift redoes it', (tester) async {
        final harness = await arrangeHarness();
        final before = {...harness.anchors.anchors};
        await pumpArrangeBody(tester, harness.cubit, arrangeV2Enabled: true);
        await harness.placement.resetAll(saveHistory: true);
        await tester.pumpAndSettle();
        expect(harness.anchors.anchors, isEmpty);

        await _press(tester, modifier);

        expect(harness.anchors.restores, hasLength(1));
        expect(harness.anchors.anchors, before);
        expect(harness.anchors.applies, isEmpty);

        await _press(tester, modifier, shift: true);

        expect(harness.anchors.restores, hasLength(2));
        expect(harness.anchors.anchors, isEmpty);
      });

      testWidgets('does nothing while the gate is off', (tester) async {
        final harness = await arrangeHarness();
        await pumpArrangeBody(tester, harness.cubit, arrangeV2Enabled: false);
        await _dragPersonOne(tester, harness);

        await _press(tester, modifier);

        expect(harness.anchors.applies, hasLength(1));
        expect(
          harness.anchors.anchors[arrangePersonOne],
          arrangePosition(9, 9),
        );
      });
    });
  }
}
