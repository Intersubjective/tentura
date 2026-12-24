import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const longRussianPersonName = 'Александра Константиновна Рождественская';
const personRowPhone = Size(360, 800);
const personRowTextScaler = TextScaler.linear(1.3);

Future<void> usePersonRowPhone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(personRowPhone);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Finder personRowType(String name) => find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString() == name,
  description: name,
);

// The feature entry points work before and after the shared widget is added.
Finder sharedPersonRow(Finder caller) => find.descendant(
  of: caller,
  matching: personRowType('TenturaListRow'),
  matchRoot: true,
);
