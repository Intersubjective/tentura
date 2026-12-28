import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../test/support/field_toolbar_checks.dart';
import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/e2e_test_helpers.dart';

Future<void> _typeQuery(WidgetTester tester) async {
  await tapAndSettle(tester, fieldSearchInput);
  await IntegrationTestWidgetsFlutterBinding.instance.takeScreenshot(
    'type-field-query',
  );
  await pumpUntil(
    tester,
    () => tester.widget<EditableText>(fieldSearchInput).controller.text == 'a',
    label: 'Chrome typed into Field search',
  );
}

Future<void> _undo(WidgetTester tester) async {
  await IntegrationTestWidgetsFlutterBinding.instance.takeScreenshot(
    'undo-field-edit',
  );
  await pumpSettleBounded(tester);
}

// Compact search covers the map. Read the mounted Field's positions without
// relying on an onstage finder while its editor has focus.
Map<String, Offset> _allPositions(ConstellationCubit field) {
  final snapshot = field.graphController.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (snapshot.resolvePosition(id) case final point?)
        id: Offset(point.x, point.y),
  };
}

const _small = Size(320, 568);
const _wide = Size(1280, 800);

Future<String> _reload(
  WidgetTester tester,
  Size size,
  String locale, {
  bool hints = false,
}) async {
  if (size == _small) {
    final platform = tester.binding.platformDispatcher
      ..textScaleFactorTestValue = 2;
    addTearDown(platform.clearTextScaleFactorTestValue);
  }
  final (person, _) = await reloadFieldWithTwoContacts(tester, size, locale);
  if (!hints) readConstellationCubit(tester).dismissFieldHoldHint();
  await pumpSettleBounded(tester);
  if (size == _small) {
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.byType(ConstellationBody)),
      ).scale(10),
      20,
    );
  }
  return person.id;
}

// Fail with the individual Flutter errors even if a helper has consumed
// them or a later assertion would otherwise obscure them.
void _testFieldJourney(String description, WidgetTesterCallback journey) {
  testWidgets(description, (tester) async {
    final report = FlutterError.onError;
    final errors = <String>[];
    FlutterError.onError = (details) {
      errors.add(details.exceptionAsString());
      report?.call(details);
    };
    try {
      await journey(tester);
      // Let the Field finish painting, then give Skwasm the unmount frames
      // before the test binding replaces the root with its post-test screen.
      // A single binding pump waits for build/paint, not browser rasterization.
      await pumpSettleBounded(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpBounded(tester);
    } finally {
      FlutterError.onError = report;
      if (errors.isNotEmpty) {
        final pending = tester.takeException();
        fail(
          [
            'Flutter reported errors during the Field journey:',
            ...errors,
            if (pending != null && !errors.contains(pending.toString()))
              pending.toString(),
          ].join('\n'),
        );
      }
    }
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (size, locale) in const [
    (_small, kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (_wide, kLocalePreferenceEn),
  ]) {
    _testFieldJourney(
      'Escape restores the search launcher before Tab after reload at $size $locale',
      (tester) async {
        await _reload(tester, size, locale);
        final search = fieldButton('search');
        await openFieldSearch(tester);
        await typeFieldQuery(tester);
        await escapeFieldPopup(tester, search);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectFieldFocus(
          tester,
          fieldButton(size == _wide ? 'select' : 'view_mode'),
        );
      },
    );
    _testFieldJourney(
      'More resumes Tab after dismissing its menu or search at $size $locale',
      (tester) async {
        await _reload(tester, size, locale);
        final more = fieldButton('more');
        final create = fieldButton('create_here');
        await tester.tap(fieldArrange);
        await pumpSettleBounded(tester);
        expect(more.hitTestable(), findsOneWidget);
        await tester.tap(more);
        await pumpSettleBounded(tester);
        expect(
          find.text(L10n.of(tester.element(more))!.constellationSearchPeople),
          findsOneWidget,
        );
        await escapeFieldPopup(tester, more);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectFieldFocus(tester, create);
        await openFieldSearch(tester, fromMore: true);
        await typeFieldQuery(tester);
        await escapeFieldPopup(tester, more);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectFieldFocus(tester, create);
      },
    );
  }

  for (final (size, locale) in const [
    (Size(375, 667), kLocalePreferenceRu),
    (_wide, kLocalePreferenceEn),
  ]) {
    _testFieldJourney(
      'Escape on the root scope closes the person panel without moving the '
      'camera after reload at $size $locale',
      (tester) async {
        final person = await _reload(tester, size, locale);
        final field = readConstellationCubit(tester);
        final marker = find.byKey(TestIds.key(TestIds.graphNode(person)));
        expect(marker.hitTestable(), findsOneWidget);
        await tester.tap(marker);
        await pumpSettleBounded(tester);
        final panel = find.byType(GraphPersonContextPanel);
        expect(panel, findsOneWidget);
        FocusManager.instance.rootScope.requestScopeFocus();
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus,
          FocusManager.instance.rootScope,
        );
        final graph = field.graphController;
        final translation = graph.sceneToViewportLocal(Offset.zero);
        final scale = graph.cameraScale;

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpSettleBounded(tester);

        expect(panel, findsNothing);
        expect(field.state.selectedPersonId, isNull);
        expect(graph.sceneToViewportLocal(Offset.zero), translation);
        expect(graph.cameraScale, scale);
      },
    );
  }

  _testFieldJourney(
    'Exit and Create keep their named touch slots on the smallest Russian phone after reload',
    (tester) async {
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      await _reload(tester, _small, kLocalePreferenceRu);
      expectCompactFieldRow(tester);
      final search = fieldButton('search');
      final create = fieldButton('create_here');
      final first = tester.getRect(search);
      final fixed = tester.getRect(create);
      await tester.tap(fieldArrange);
      await pumpSettleBounded(tester);
      expectCompactFieldRow(tester, arranging: true);
      expect(tester.getRect(fieldExit), first);
      expect(tester.getRect(create), fixed);
      await tester.tap(fieldExit);
      await pumpSettleBounded(tester);
      expect(tester.getRect(search), first);
      expect(tester.getRect(create), fixed);
    },
  );

  for (final (size, locale) in const [
    (_small, kLocalePreferenceRu),
    (_wide, kLocalePreferenceEn),
  ]) {
    _testFieldJourney(
      'search undo preserves the saved drag until map undo at $size $locale',
      (tester) async {
        if (size == _small) {
          final platform = tester.binding.platformDispatcher
            ..textScaleFactorTestValue = 2;
          addTearDown(platform.clearTextScaleFactorTestValue);
        }
        // Keep the dragged node in view at normal zoom, clear of the camera rail.
        final (_, person) = await reloadFieldWithTwoContacts(
          tester,
          size,
          locale,
          secondAnchor: const Offset(0.9, 0.5),
        );
        final context = tester.element(find.byType(ConstellationBody));
        expect(
          MediaQuery.textScalerOf(context).scale(10),
          size == _small ? 20 : 10,
        );
        final field = readConstellationCubit(tester)..dismissFieldHoldHint();
        await pumpSettleBounded(tester);
        await tester.tap(fieldArrange);
        await pumpSettleBounded(tester);
        await tester.tap(
          find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
        );
        await pumpSettleBounded(tester);
        final initial = _allPositions(field);
        expect(field.canUndoArrangement, isFalse);
        var historyChanges = 0;
        final subscription = field.arrangementHistoryChanges.listen(
          (_) => historyChanges++,
        );
        addTearDown(subscription.cancel);
        await dragFieldPerson(tester, person.graphNodeId);
        await pumpUntil(
          tester,
          () =>
              field.canUndoArrangement && !field.state.hasPendingPlacementWrite,
          label: 'saved drag',
        );
        final moved = _allPositions(field);
        expect(moved, isNot(initial));
        expect(historyChanges, greaterThan(0));
        final savedHistory = historyChanges;
        await tester.tap(fieldExit);
        await pumpSettleBounded(tester);
        await openFieldSearch(tester);
        await _typeQuery(tester);
        await _undo(tester);
        expect(_allPositions(field), moved);
        expect(
          historyChanges,
          savedHistory,
          reason: 'text editing must not mutate map undo history',
        );
        expect(field.canUndoArrangement, isTrue);
        expect(field.canRedoArrangement, isFalse);
        expect(
          tester.widget<EditableText>(fieldSearchInput).controller.text,
          isEmpty,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpSettleBounded(tester);
        expect(fieldSearchInput, findsNothing);
        expect(find.byType(ConstellationBody), findsOneWidget);
        expect(_allPositions(readConstellationCubit(tester)), moved);
        await tester.tap(find.byType(InteractiveViewer));
        await pumpSettleBounded(tester);
        await _undo(tester);
        await pumpUntil(
          tester,
          () =>
              field.canRedoArrangement && !field.state.hasPendingPlacementWrite,
          label: 'map undo',
        );
        expect(historyChanges, greaterThan(savedHistory));
        expect(field.canUndoArrangement, isFalse);
        expect(_allPositions(field), initial);
        await tester.tap(fieldArrange);
        await pumpSettleBounded(tester);
        await openFieldSearch(tester, fromMore: true);
        await _typeQuery(tester);
        final afterMapUndo = historyChanges;
        await _undo(tester);
        expect(
          tester.widget<EditableText>(fieldSearchInput).controller.text,
          isEmpty,
        );
        expect(historyChanges, afterMapUndo);
        expect(
          _allPositions(field),
          initial,
        );
        expect(field.canRedoArrangement, isTrue);
      },
    );
  }

  for (final expanded in [false, true]) {
    _testFieldJourney(
      'the expanded group avoids the hint after reload at the ${expanded ? 'full' : 'peek'} detent',
      (tester) async {
        final peer = await _reload(
          tester,
          _small,
          kLocalePreferenceRu,
          hints: true,
        );
        final field = readConstellationCubit(tester);
        for (var i = 0; i < 16; i++) {
          await createPublishedBeacon(
            title: uniqueRequestTitle('Field group $i'),
          );
        }
        await field.load();
        await pumpSettleBounded(tester);
        await checkFieldCollapse(tester, field, peer, expanded: expanded);
      },
    );
  }
}
