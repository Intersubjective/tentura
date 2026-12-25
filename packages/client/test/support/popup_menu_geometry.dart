import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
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

/// The tappable row hosting [label] in an open popup or compact sheet menu.
Finder overflowMenuRowFor(String label) {
  final text = find.text(label);
  return find.ancestor(
    of: text,
    matching: find.byWidgetPredicate(
      (w) => w is PopupMenuItem || w is ListTile,
    ),
  );
}

String? _plainText(Widget? widget) {
  if (widget == null) return null;
  if (widget is Text) return widget.data ?? widget.textSpan?.toPlainText();
  if (widget is TenturaMenuItemLabel) {
    return widget.label;
  }
  if (widget is PopupMenuItem) {
    return _plainText(widget.child);
  }
  if (widget is SingleChildRenderObjectWidget) {
    return _plainText(widget.child);
  }
  if (widget is MultiChildRenderObjectWidget) {
    for (final child in widget.children) {
      if (_plainText(child) case final label?) return label;
    }
  }
  return null;
}

/// Visible labels in the open overflow menu (anchored popup or compact sheet).
List<String> openOverflowMenuLabels(WidgetTester tester) {
  if (overflowMenuUsesSheet(tester)) {
    final sheet = find.byType(TenturaSheetBody);
    return [
      for (final row
          in find
              .descendant(
                of: sheet,
                matching: find.byWidgetPredicate(
                  (w) => w is ListTile,
                ),
              )
              .evaluate())
        ?_plainText((row.widget as ListTile).title),
    ].nonNulls.toList();
  }
  final fromItems = [
    for (final row in find.byType(PopupMenuItem).evaluate())
      ...[
        ?_plainText((row.widget as PopupMenuItem).child),
        for (final text
            in find
                .descendant(
                  of: find.byWidget(row.widget),
                  matching: find.byType(Text),
                )
                .evaluate())
          ?(text.widget as Text).data,
      ].nonNulls,
  ];
  if (fromItems.isNotEmpty) return fromItems;
  // Fallback: some routes paint menu labels without PopupMenuItem nodes in the
  // tester tree (wide layouts using showMenu).
  return [
    for (final text
        in find
            .descendant(
              of: find.bySubtype<PopupMenuEntry<void>>(),
              matching: find.byType(Text),
            )
            .evaluate())
      ?(text.widget as Text).data,
  ].nonNulls.toList();
}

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
