import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pressFieldHistoryShortcut(
  WidgetTester tester,
  LogicalKeyboardKey modifier, {
  required bool redo,
}) async {
  await tester.sendKeyDownEvent(modifier);
  if (redo) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (redo) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
}
