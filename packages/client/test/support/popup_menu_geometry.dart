import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_sheet_body.dart';

/// Whether an overflow menu is open as a compact bottom sheet.
bool overflowMenuUsesSheet(WidgetTester tester) =>
    find.byType(TenturaSheetBody).evaluate().isNotEmpty;

/// Opens an overflow trigger and waits until its menu or sheet is on screen.
Future<void> tapOverflowMenuTrigger(WidgetTester tester, Finder trigger) async {
  await tester.ensureVisible(trigger);
  await tester.tap(trigger);
  await tester.pump();
  await tester.pumpAndSettle();
}

bool _inSheet(Element element) =>
    element.findAncestorWidgetOfExactType<TenturaSheetBody>() != null;

/// The ⋮ button of a row or an app bar.
final Finder overflowMenuButton = find.byWidgetPredicate(
  (w) =>
      w is IconButton &&
      w.icon is Icon &&
      (w.icon as Icon).icon == Icons.more_vert,
  description: '⋮ menu button',
);

/// The entries of the open menu, an anchored popup or a compact sheet.
final Finder overflowMenuRows = find.byElementPredicate(
  (e) => e.widget is PopupMenuItem || (e.widget is ListTile && _inSheet(e)),
  description: 'open overflow menu entries',
);

/// The dividers of the open menu.
final Finder overflowMenuDividers = find.byElementPredicate(
  (e) => e.widget is PopupMenuDivider || (e.widget is Divider && _inSheet(e)),
  description: 'open overflow menu dividers',
);

/// The tappable row hosting [label] in an open popup or compact sheet menu.
Finder overflowMenuRowFor(String label) =>
    find.ancestor(of: find.text(label), matching: overflowMenuRows);

/// Whether the single entry [row] can be chosen.
bool overflowMenuRowEnabled(WidgetTester tester, Finder row) =>
    switch (tester.widget(row)) {
      final PopupMenuItem<Object?> item => item.enabled,
      final ListTile tile => tile.enabled,
      final other => throw StateError('Not a menu entry: $other'),
    };

/// What the entry [row] shows, as its call site built it.
Widget? overflowMenuRowChild(WidgetTester tester, Finder row) =>
    switch (tester.widget(row)) {
      final PopupMenuItem<Object?> item => item.child,
      final ListTile tile => tile.title,
      final other => throw StateError('Not a menu entry: $other'),
    };

/// The label of every entry of the open menu, top to bottom, without the
/// explanation an entry may show under it.
List<String> openOverflowMenuLabels(WidgetTester tester) => [
  for (final row in overflowMenuRows.evaluate())
    tester
            .widget<Text>(
              find
                  .descendant(
                    of: find.byElementPredicate((e) => e == row),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .data ??
        '',
];

/// Whether [label] is shown in the open overflow menu.
bool overflowMenuShowsLabel(WidgetTester tester, String label) =>
    overflowMenuRowFor(label).evaluate().isNotEmpty;

Future<void> closeOpenOverflowMenu(WidgetTester tester, Finder scope) async {
  final navigator = Navigator.of(tester.element(scope));
  if (navigator.canPop()) {
    navigator.pop();
    await tester.pumpAndSettle();
  }
}

Future<void> tapOverflowMenuLabel(WidgetTester tester, String label) async {
  final row = overflowMenuRowFor(label);
  expect(row, findsOneWidget);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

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
