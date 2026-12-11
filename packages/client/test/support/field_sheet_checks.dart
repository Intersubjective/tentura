import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'phone_surface.dart';

Future<void> useFieldSheetPhone(WidgetTester tester) async {
  // MediaQuery reads the view dimensions; the test surface alone only
  // changes the constraints given to the render tree.
  if (!kIsWeb) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
  }
  await usePhoneSurface(tester);
}

// The frames do not exist on the starting revision. Match the rendered widget
// names in the production subtree so the red baseline compiles. Once the
// frame classes land, replace these lookups with typed find.byType finders.
Finder sheetPart(String name, Finder sheet) => find.descendant(
  of: sheet,
  matchRoot: true,
  matching: find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == name,
    description: name,
  ),
);

final topBottomSheet = find.byType(BottomSheet).last;

void expectHiddenSheetState(WidgetTester tester, String? message) {
  final spinner = find.descendant(
    of: topBottomSheet,
    matching: find.byType(TenturaCircularProgress),
  );
  final notice = find.descendant(
    of: topBottomSheet,
    matching: find.byType(TenturaEmptyState),
  );
  expect(spinner, message == null ? findsOneWidget : findsNothing);
  expect(notice, message == null ? findsNothing : findsOneWidget);
  if (message == null) {
    final bounds = tester.getRect(topBottomSheet);
    expect(tester.getCenter(spinner).dx, bounds.center.dx);
    final center = find
        .ancestor(of: spinner, matching: find.byType(Center))
        .first;
    expect(tester.getCenter(spinner), tester.getCenter(center));
  } else {
    expect(
      find.descendant(of: notice, matching: find.text(message)),
      findsOneWidget,
    );
  }
  expect(
    find.descendant(of: topBottomSheet, matching: find.byType(Card)),
    findsNothing,
  );
}

bool hasTonalColors(WidgetTester tester, Finder action) {
  final button = tester.widget(action);
  if (button is! FilledButton) return false;
  final context = tester.element(action);
  final scheme = Theme.of(context).colorScheme;
  final style = button
      .defaultStyleOf(context)
      .merge(button.themeStyleOf(context))
      .merge(button.style);
  return style.backgroundColor?.resolve({}) == scheme.secondaryContainer &&
      style.foregroundColor?.resolve({}) == scheme.onSecondaryContainer;
}

void expectSheetBounds(
  WidgetTester tester,
  List<Finder> targets,
  List<Rect> bounds,
) {
  expect(targets.length, bounds.length);
  for (final (index, finder) in targets.indexed) {
    final actual = tester.getRect(finder);
    final expected = bounds[index];
    expect(
      (actual.topLeft - expected.topLeft).distance,
      lessThan(0.1),
      reason: '$finder: expected $expected, got $actual',
    );
    expect(
      (actual.bottomRight - expected.bottomRight).distance,
      lessThan(0.1),
      reason: '$finder: expected $expected, got $actual',
    );
  }
}
