import 'package:auto_route/auto_route.dart' show TabsRouter;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_stub.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_sync.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import 'constellation_arrange_harness.dart';

final _fieldIndex = HomeTabSpec.forTab(HomeTab.constellation).index;
final _workIndex = HomeTabSpec.forTab(HomeTab.work).index;
final _body = find.byType(ConstellationBody);
final _bar = find.byType(ConstellationRearrangePreviewBar);
final _done = find.byKey(const Key('constellation.arranging.done'));

Map<String, Offset> fieldPositions(ConstellationCubit field) {
  final snapshot = field.graphController.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (snapshot.resolvePosition(id) case final point?)
        id: Offset(point.x, point.y),
  };
}

bool fieldCanPop(WidgetTester tester) => tester
    .widget<PopScope<Object?>>(
      find
          .ancestor(of: _body, matching: find.bySubtype<PopScope<Object?>>())
          .first,
    )
    .canPop;

// Only the VM history port is simulated. The screen handles each pop.
class FieldBrowser {
  FieldBrowser(this.tester, ConstellationSelectionCubit selection) {
    // Selection alone cannot report a modal route or a layout preview.
    // Observe the same screen binding as the web adapter instead.
    fieldHistoryForTest = (arranging, onPop) => sync.sync(
      arranging: arranging,
      onPopWhileArranging: onPop == null
          ? null
          : () {
              expect(selection.state.handlesBack, isTrue);
              callbacks++;
              onPop();
            },
    );
    addTearDown(tearDownFieldArrangingBrowserBackForTest);
  }

  final WidgetTester tester;
  final calls = <String>[];
  int callbacks = 0;
  late final sync = FieldArrangingBrowserBackSync(
    pushState: () => calls.add('push'),
    replaceState: () => calls.add('replace'),
    back: () => calls.add('back'),
  );

  // A propagated pop reaches the navigator, not the Field callback. The
  // Chrome test also checks this with a listener registered after Field.
  Future<void> backToModal(Finder sheet) async {
    expect(ModalRoute.of(tester.element(sheet))?.isCurrent, isTrue);
    final before = callbacks;
    expect(sync.onPopState(), isFalse, reason: 'the modal owns this pop');
    expect(callbacks, before);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(callbacks, before);
    expect(sync.backInvocationCount, 0);
  }

  Future<void> back() async {
    final before = callbacks;
    expect(sync.onPopState(), isTrue);
    // The fixed layout arrives asynchronously; advance actual frames so
    // its 350 ms transition starts before the end of the 400 ms window.
    await tester.pump();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(callbacks, before + 1);
    expect(sync.backInvocationCount, 0);
  }
}

Future<void> expectPreviewBackSteps(
  WidgetTester tester,
  ArrangeHarness h,
  TabsRouter tabs,
  ConstellationSelectionCubit selection, {
  FieldBrowser? browser,
  List<String> previousCalls = const [],
}) async {
  final field = h.cubit;
  final before = fieldPositions(field);
  expect(before.length, greaterThan(1));
  final writes = h.anchors.applies.length;
  field.previewRearrangeAll();
  await tester.pumpAndSettle();
  expect(field.state.rearrangePreview, isNotNull);
  expect(
    find.text(
      L10nRu().constellationRearrangePreview(
        field.state.rearrangePreview!.movingCount,
      ),
    ),
    findsOneWidget,
  );
  expect(fieldPositions(field), isNot(equals(before)));
  expect(fieldCanPop(tester), isFalse);
  if (browser != null) expect(browser.calls, [...previousCalls, 'push']);

  Future<void> back() async {
    if (browser != null) {
      await browser.back();
    } else {
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
    }
    expect(tabs.activeIndex, _fieldIndex);
    expect(h.anchors.applies, hasLength(writes));
  }

  await back();
  expect(field.state.rearrangePreview, isNull);
  expect(_bar, findsNothing);
  expect(fieldPositions(field), before);
  expect(selection.state.arranging, isTrue);
  expect(_done, findsOneWidget);
  expect(fieldCanPop(tester), isFalse);
  if (browser != null) {
    expect(browser.sync.sentinelPushed, isTrue);
    expect(browser.calls, [...previousCalls, 'push', 'push']);
  }

  await back();
  expect(selection.state, ConstellationMultiSelection.empty);
  expect(_done, findsNothing);
  await expectBackDelegatesToWork(
    tester,
    tabs,
    field,
    selection,
    browser: browser,
    expectedCallbacks: 2,
    previousCalls: previousCalls,
  );
  expect(h.anchors.applies, hasLength(writes));
}

Future<void> expectBackDelegatesToWork(
  WidgetTester tester,
  TabsRouter tabs,
  ConstellationCubit field,
  ConstellationSelectionCubit selection, {
  required FieldBrowser? browser,
  required int expectedCallbacks,
  List<String> previousCalls = const [],
}) async {
  expect(tabs.activeIndex, _fieldIndex);
  expect(selection.state, ConstellationMultiSelection.empty);
  expect(fieldCanPop(tester), isTrue);
  final expectedCalls = [...previousCalls, 'push', 'push'];
  if (browser != null) {
    expect(browser.sync.sentinelPushed, isFalse);
    expect(browser.calls, expectedCalls);
    final state = field.state;
    expect(browser.sync.onPopState(), isFalse);
    await tester.pump();
    expect(field.state, state);
    expect(tabs.activeIndex, _fieldIndex);
    expect(browser.callbacks, expectedCallbacks);
    expect(browser.sync.backInvocationCount, 0);
    expect(browser.calls, expectedCalls);
  }
  // Deliver the *same* unconsumed pop to the app router. A false result
  // alone would not reveal a stale PopScope still blocking navigation.
  expect(await tester.binding.handlePopRoute(), isTrue);
  await tester.pumpAndSettle();
  expect(tabs.activeIndex, _workIndex);
  expect(find.text('work-root'), findsOneWidget);
  expect(_body, findsNothing);
  expect(selection.state, ConstellationMultiSelection.empty);
  if (browser != null) {
    expect(browser.callbacks, expectedCallbacks);
    expect(browser.sync.backInvocationCount, 0);
    expect(browser.calls, expectedCalls);
  }
}
