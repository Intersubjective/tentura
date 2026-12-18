import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'a11y_focus.dart';

SemanticsNode personRowButton(String name, {String? excludeLabel}) {
  final buttons = find.semantics.byPredicate((node) {
    final data = node.getSemanticsData();
    return !node.isMergedIntoParent &&
        data.label.contains(name) &&
        data.label != excludeLabel &&
        data.flagsCollection.isButton &&
        data.hasAction(SemanticsAction.tap);
  }).evaluate();
  expect(buttons, hasLength(1), reason: 'One named row button for $name');
  final node = buttons.single;
  // SemanticsFlags encodes focusability through the focus tristate.
  // Check the exported flag directly, regardless of current focus.
  // ignore: deprecated_member_use
  expect(node.hasFlag(SemanticsFlag.isFocusable), isTrue);
  return node;
}

void tapPersonRowButton(String name, {String? excludeLabel}) {
  final node = personRowButton(name, excludeLabel: excludeLabel);
  node.owner!.performAction(node.id, SemanticsAction.tap);
}

bool personRowHasFocus(String name, {String? excludeLabel}) =>
    focusedSemanticsNodes().any(
      (node) => node.label.contains(name) && node.label != excludeLabel,
    );

Future<void> tabToPersonRow(
  WidgetTester tester,
  String name, {
  String? excludeLabel,
}) async {
  for (var tab = 0; tab < 24; tab++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (personRowHasFocus(name, excludeLabel: excludeLabel)) return;
  }
  fail('Tab did not reach the row for $name');
}
