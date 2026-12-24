import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Measures the visible menu surface through one of its entries.
Rect popupMenuRect(WidgetTester tester, Finder entry) {
  expect(entry, findsOneWidget);
  return tester.getRect(
    find.ancestor(of: entry, matching: find.byType(Material)).first,
  );
}

void expectPopupAtPointer(Rect menu, Offset pointer) {
  expect(
    (menu.topLeft - pointer).distance,
    lessThan(1),
    reason:
        'The menu should start at $pointer when it fits there. '
        'Its actual top-left was ${menu.topLeft}.',
  );
}

/// Compares with the visible edge of a rect-anchored Material menu.
void expectPopupAtAnchor(Rect menu, Rect anchor, Rect overlay) {
  const edgePadding = 8.0;
  final left = anchor.left - overlay.left <= overlay.right - anchor.right
      ? anchor.left
      : anchor.right - menu.width;
  final expected = Offset(
    left.clamp(
      overlay.left + edgePadding,
      overlay.right - edgePadding - menu.width,
    ),
    anchor.top.clamp(
      overlay.top + edgePadding,
      overlay.bottom - edgePadding - menu.height,
    ),
  );
  expect(
    (menu.topLeft - expected).distance,
    lessThan(1),
    reason: 'Menu at ${menu.topLeft} should align to $anchor at $expected.',
  );
}
