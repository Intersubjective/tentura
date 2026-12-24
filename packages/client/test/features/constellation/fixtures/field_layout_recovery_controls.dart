import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

final arrangementUndo = find.byKey(const Key('constellation.arranging.undo'));
final arrangementRedo = find.byKey(const Key('constellation.arranging.redo'));
final layoutRecovery = find.byKey(const Key('constellation.arranging.more'));

L10n fieldLayoutCopy(WidgetTester tester) =>
    L10n.of(tester.element(find.byType(ConstellationBody)))!;

List<String> recoveryLabels(L10n copy) => [
  copy.constellationLayoutHistory,
  copy.constellationSaveFavourite,
  copy.constellationRestoreFavourite,
  copy.constellationResetPositions,
];

List<String> automaticLayoutLabels(L10n copy) => [
  copy.constellationTidyUp,
  copy.constellationRearrange,
  copy.constellationRearrangeEveryone,
];

Future<void> tapLayoutControl(WidgetTester tester, Finder control) async {
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

/// Start from the camera, not by setting selection or entering Arranging on
/// the Cubit. Reopening the menu in the same session doesn't re-enter the mode.
Future<void> openLayoutRecovery(WidgetTester tester) async {
  final camera = find.byKey(const Key('constellation.camera.arrange'));
  if (camera.evaluate().isNotEmpty) {
    await tapLayoutControl(tester, camera);
  }
  await tapLayoutControl(tester, layoutRecovery);
}

/// The submenu's title isn't specified. Find the additional navigation row
/// beside the four recovery actions, without binding the tests to new copy.
Finder automaticLayoutEntry(L10n copy) => find.byWidgetPredicate(
  (widget) =>
      widget is TenturaMenuTile &&
      !recoveryLabels(copy).contains(widget.title) &&
      !automaticLayoutLabels(copy).contains(widget.title),
  description: 'the entry for automatic layout actions in the recovery menu',
);

Future<void> openAutomaticLayoutActions(WidgetTester tester) async {
  await openLayoutRecovery(tester);
  final copy = fieldLayoutCopy(tester);
  await tapLayoutControl(tester, automaticLayoutEntry(copy));
  for (final label in automaticLayoutLabels(copy)) {
    expect(find.text(label), findsOneWidget);
  }
}
