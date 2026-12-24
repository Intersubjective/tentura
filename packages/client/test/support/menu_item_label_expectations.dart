import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void expectSharedMenuItemLabel(
  Widget? child, {
  required String label,
  required bool destructive,
}) {
  // The widget is under test through a real menu. Resolve its type at runtime
  // so an absent component fails an assertion instead of preventing the run.
  expect(
    child.runtimeType.toString(),
    'TenturaMenuItemLabel',
    reason: label,
  );
  final dynamic menuLabel = child;
  // ignore: avoid_dynamic_calls -- the public field is checked after the type.
  expect(menuLabel.destructive, destructive, reason: label);
}
