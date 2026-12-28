import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// [dot] stands right after the text of its title's first line and level with
/// it, wherever the title is.
void expectDotAfterTitle(WidgetTester tester, Finder dot) {
  expect(dot, findsOneWidget);
  final title = find.ancestor(
    of: dot,
    matching: find.byType(TenturaUnreadTitle),
  );
  expect(title, findsOneWidget, reason: 'the dot belongs to a title');
  final text = tester.renderObject<RenderParagraph>(
    find.descendant(of: title, matching: find.byType(RichText)).first,
  );
  final boxes = text.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: text.text.toPlainText().trimRight().length,
    ),
  );
  final top = boxes.map((box) => box.top).reduce((a, b) => a < b ? a : b);
  final firstLine = boxes.where((box) => box.top < top + 1);
  final origin = text.localToGlobal(Offset.zero);
  final rect = tester.getRect(dot);
  final tt = tester.element(dot).tt;
  if (Directionality.of(tester.element(dot)) == TextDirection.ltr) {
    // A line that ends before a menu has its last letter widened, so its end
    // is taken from the letters before it.
    final end = firstLine
        .where((box) => box.right - box.left > 0)
        .map((box) => box.right)
        .reduce((a, b) => a > b ? a : b);
    expect(rect.left, lessThanOrEqualTo(origin.dx + end + tt.iconTextGap + 1));
    expect(rect.left, greaterThan(origin.dx));
    if (boxes.length == 1) {
      expect(rect.left, closeTo(origin.dx + end + tt.iconTextGap, 1));
    }
  }
  expect(
    rect.center.dy,
    closeTo(origin.dy + (firstLine.first.top + firstLine.first.bottom) / 2, 1),
    reason: 'the dot is level with the first line',
  );
}
