import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_arranging_toolbar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/field_toolbar_checks.dart';
import '../../support/phone_surface.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/field_layout_recovery_controls.dart';
import 'fixtures/floating_field_test_harness.dart';

void main() {
  group(floatingFieldTestGroup, () {
    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'Arranging floats on a card and keeps its history, select and menu actions; tidy in the menu (${brightness.name}, ${size.width})',
          (tester) async {
            final server = LayoutHistoryServer();
            final harness = (await tester.runAsync(
              () => layoutHistoryHarness(server),
            ))!;
            final cubit = harness.cubit;
            final selection = constellationSelectionForFieldBodyTests()
              ..enterArranging();
            addTearDown(selection.close);
            await pumpFloatingFieldControl(
              tester,
              BlocProvider.value(
                value: selection,
                child: ConstellationArrangingToolbar(cubit: cubit),
              ),
              size: size,
              brightness: brightness,
            );
            final bar = find.byType(ConstellationArrangingToolbar);
            final surfaces = floatingSurfaces(floatingControlSurfaces(bar));
            final context = tester.element(bar);
            final card = context.tt.card;
            final menuLabel = L10n.of(context)!.constellationLayoutHistory;
            Future<void> tapAction(String name) async {
              await tester.tap(
                find.byKey(Key('constellation.arranging.$name')),
              );
              await tester.pumpAndSettle();
            }

            final original = server.anchors[arrangePersonOne];
            final moved = arrangePosition(9, 9);
            harness.placement.place(
              parent: arrangePersonOne,
              position: moved,
              companions: const [],
            );
            await tester.pumpAndSettle();
            expect(server.anchors[arrangePersonOne], moved);
            final beforeUndo = server.batches.length;
            await tapAction('undo');
            expect(server.anchors[arrangePersonOne], original);
            expect(server.batches, hasLength(beforeUndo + 1));
            await tapAction('redo');
            expect(server.anchors[arrangePersonOne], moved);
            expect(server.batches, hasLength(beforeUndo + 2));

            // 99ugy.28: Tidy up left the toolbar for the recovery menu's
            // automatic layout page; reach it through the More action.
            final copy = L10n.of(context)!;
            expect(
              find.byKey(const Key('constellation.arranging.tidy')),
              findsNothing,
            );
            final snapshots = server.snapshots.length;
            await tapAction('more');
            await tester.tap(find.text(copy.constellationAutomaticLayout));
            await tester.pumpAndSettle();
            await tester.tap(find.text(copy.constellationTidyUp));
            await tester.pumpAndSettle();
            expect(server.snapshots, hasLength(snapshots + 1));
            expect(selection.state.selecting, isFalse);
            await tapAction('select');
            expect(selection.state.selecting, isTrue);
            await tapAction('more');
            expect(find.text(menuLabel), findsOneWidget);
            expectFloatingCard(surfaces, card, brightness);
          },
        );
      }
    }
  });

  testWidgets('Arranging toolbar hint renders in RU at phone width', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final harness = await arrangeHarness();
    final selection = constellationSelectionForFieldBodyTests()
      ..enterArranging();
    await pumpArrangeControls(
      tester,
      harness.cubit,
      arrangeV2Enabled: true,
      selection: selection,
      locale: const Locale('ru'),
    );

    final hint = find.byKey(const Key('constellation.arranging.hint'));
    expect(hint, findsOneWidget);
    expect(
      tester.widget<Text>(hint).data,
      L10nRu().constellationArrangingHintTouch,
    );
  });

  for (final (surface, locale) in [
    (const Size(320, 568), const Locale('ru')),
    (kPhoneSurface, const Locale('ru')),
    (const Size(1280, 800), const Locale('en')),
  ]) {
    testWidgets('Unselected Field opens recovery at $surface $locale', (
      tester,
    ) async {
      final h = (await tester.runAsync(
        () => layoutHistoryHarness(LayoutHistoryServer()),
      ))!;
      final selection = constellationSelectionForFieldBodyTests();
      addTearDown(selection.close);
      if (surface == kPhoneSurface) await usePhoneSurface(tester);
      await pumpArrangeBody(
        tester,
        h.cubit,
        arrangeV2Enabled: true,
        selection: selection,
        surface: surface,
        locale: locale,
      );
      await tapLayoutControl(tester, fieldArrange);
      final copy = fieldLayoutCopy(tester);
      expect(selection.state.isEmpty, isTrue);
      expect(selection.state.sector, isNull);
      expect(selection.state.selecting, isFalse);
      expect(arrangementUndo.hitTestable(), findsOneWidget);
      expect(arrangementRedo.hitTestable(), findsOneWidget);
      expect(
        find.byTooltip(copy.constellationUndo).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byTooltip(copy.constellationRedo).hitTestable(),
        findsOneWidget,
      );
      final toolbar = find.byKey(const Key('constellation.arranging.toolbar'));
      expect(toolbar, findsOneWidget);
      final topTidy = find.descendant(
        of: toolbar,
        matching: find.byTooltip(copy.constellationTidyUp),
      );
      final topLabels = [
        for (final label in automaticLayoutLabels(copy))
          find.descendant(of: toolbar, matching: find.text(label)),
      ];
      // Record the toolbar before a modal route covers it.
      final topAutomatic = [
        ...topLabels,
        topTidy,
      ].expand((f) => f.evaluate()).toList();
      await tapLayoutControl(tester, layoutRecovery);
      for (final label in recoveryLabels(copy)) {
        expect(find.text(label), findsOneWidget);
      }
      await tapLayoutControl(
        tester,
        find.text(copy.constellationLayoutHistory),
      );
      expect(find.byType(ConstellationLayoutHistorySheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tapLayoutControl(tester, find.text(copy.buttonCancel));
      await openLayoutRecovery(tester);
      final firstLevelAutomatic = [
        for (final label in automaticLayoutLabels(copy))
          if (find.text(label).evaluate().isNotEmpty) label,
      ];
      expect(
        topAutomatic,
        isEmpty,
        reason: 'automatic layout commands stay out of the toolbar',
      );
      expect(
        firstLevelAutomatic,
        isEmpty,
        reason: 'automatic layout commands stay out of the recovery menu',
      );
      await tapLayoutControl(tester, automaticLayoutEntry(copy));
      for (final label in automaticLayoutLabels(copy)) {
        final command = find.text(label);
        expect(command, findsOneWidget);
        await tester.ensureVisible(command);
        expect(command.hitTestable(), findsOneWidget);
      }
      expect(selection.state.isEmpty, isTrue);
      expect(selection.state.selecting, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Unselected Field disables history and layout controls during a drag',
    (tester) async {
      final h = await arrangeHarness(initial: {});
      final selection = constellationSelectionForFieldBodyTests();
      addTearDown(selection.close);
      await pumpArrangeBody(
        tester,
        h.cubit,
        arrangeV2Enabled: true,
        selection: selection,
      );
      h.cubit.dismissFieldHoldHint();
      await tapLayoutControl(tester, fieldArrange);
      VoidCallback? callback(Finder finder) =>
          tester.widget<IconButton>(finder).onPressed;
      expect(callback(arrangementUndo), isNull);
      expect(callback(arrangementRedo), isNull);
      await tapLayoutControl(
        tester,
        find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
      );
      final end =
          h.cubit.graphController.getPositionForId('fp:p2') +
          const Offset(50, 30);
      h.cubit.beginDragExisting(target: arrangePersonTwo);
      await h.cubit.onExistingNodeDrop(
        target: arrangePersonTwo,
        sceneCentre: end,
      );
      await tester.pumpAndSettle();
      expect(h.anchors.applies, hasLength(1));
      expect(selection.state.isEmpty, isTrue);
      expect(callback(arrangementUndo), isNotNull);
      expect(callback(arrangementRedo), isNull);
      await tapLayoutControl(tester, arrangementUndo);
      expect(callback(arrangementUndo), isNull);
      expect(callback(arrangementRedo), isNotNull);
      await openLayoutRecovery(tester);
      final automatic = automaticLayoutEntry(fieldLayoutCopy(tester));
      final entryWasEnabled = tester
          .widgetList<TenturaMenuTile>(automatic)
          .where((tile) => tile.onTap != null)
          .length;
      // A drag starting with the menu already open exercises the menu's guard,
      // independently of the guard on the button that launches it.
      h.cubit.beginDragExisting(target: arrangePersonTwo);
      await tester.pumpAndSettle();
      expect(
        h.cubit.state.placementPhase,
        ConstellationPlacementPhase.draggingExisting,
      );
      expect(callback(arrangementUndo), isNull);
      expect(callback(arrangementRedo), isNull);
      expect(callback(layoutRecovery), isNull);
      expect(
        entryWasEnabled,
        1,
        reason: 'the deeper entry was enabled before the drag',
      );
      expect(automatic, findsOneWidget);
      expect(tester.widget<TenturaMenuTile>(automatic).onTap, isNull);
    },
  );
}
