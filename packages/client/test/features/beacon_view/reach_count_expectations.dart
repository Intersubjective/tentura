// What a reader of the Reach row must see: the whole forward count, next to a
// usable Forward.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Asserts that [countText] is drawn in full (wrapping is fine, cutting is
/// not) in the same row as an uncut, 48 px high [forwardLabel] action.
void expectReachCountUncutBesideForward(
  WidgetTester tester, {
  required String countText,
  required String forwardLabel,
}) {
  final count = find.textContaining(countText, findRichText: true);
  expect(count, findsWidgets, reason: 'the whole count is on screen');
  final row = find.ancestor(
    of: count.first,
    matching: find.byType(TenturaListRow),
  );
  expect(row, findsOneWidget);
  final forward = find.descendant(of: row, matching: find.text(forwardLabel));
  expect(forward, findsOneWidget, reason: 'Forward stays in the Reach row');
  final button = find.ancestor(
    of: forward,
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  expect(button, findsOneWidget);

  RenderParagraph paragraphOf(Finder text) => tester.renderObject(
    find
        .descendant(
          of: text,
          matching: find.byType(RichText),
          matchRoot: true,
        )
        .first,
  );
  for (final (name, finder) in [
    (countText, count.first),
    (forwardLabel, forward),
  ]) {
    final paragraph = paragraphOf(finder);
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: '"$name" must not be truncated',
    );
    // Visible characters only: the space a line wraps at may hang past it.
    final boxes = [
      for (final word in RegExp(r'\S+').allMatches(
        paragraph.text.toPlainText(),
      ))
        ...paragraph.getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        ),
    ];
    expect(boxes, isNotEmpty);
    expect(
      [for (final box in boxes) box.right <= paragraph.size.width + 0.5],
      everyElement(isTrue),
      reason: '"$name" must not be clipped at the side',
    );
    expect(
      [for (final box in boxes) box.bottom <= paragraph.size.height + 0.5],
      everyElement(isTrue),
      reason: '"$name" must not be clipped at the bottom',
    );
  }

  final countRect = tester.getRect(count.first);
  final buttonRect = tester.getRect(button);
  final rowRect = tester.getRect(row);
  expect(buttonRect.height, greaterThanOrEqualTo(48));
  expect(countRect.overlaps(buttonRect), isFalse);
  expect(countRect.top, greaterThanOrEqualTo(rowRect.top));
  expect(countRect.bottom, lessThanOrEqualTo(rowRect.bottom));
  expect(buttonRect.right, lessThanOrEqualTo(rowRect.right));
}
