import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/tentura_sheet_body.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

Finder fieldButton(String name) =>
    find.byKey(Key('constellation.app_bar.$name'));

/// The top bar itself (not an opened overflow menu) offers creation alongside
/// search and the switch to the other view.
void expectFieldCreationTargets(WidgetTester tester, Finder toolbar) {
  expect(tester.takeException(), isNull);
  for (final name in ['create_here', 'search', 'view_mode']) {
    final control = find.descendant(of: toolbar, matching: fieldButton(name));
    final target = control.hitTestable();
    expect(target, findsOneWidget, reason: name);
    if (name == 'create_here') {
      expect(
        tester.getSize(target).shortestSide,
        greaterThanOrEqualTo(kMinInteractiveDimension),
      );
    }
  }
}

/// The visible actions in reading order; count all entries, not only the
/// expected labels, so accidental extra or duplicated actions fail.
List<String> fieldCreationMenuLabels(WidgetTester tester) {
  final items = find.bySubtype<PopupMenuItem<dynamic>>().hitTestable();
  final ordered = [
    for (var i = 0; i < items.evaluate().length; i++) items.at(i),
  ]..sort((a, b) => tester.getTopLeft(a).dy.compareTo(tester.getTopLeft(b).dy));
  return [
    for (final item in ordered)
      tester
          .widget<Text>(find.descendant(of: item, matching: find.byType(Text)))
          .data!,
  ];
}

final fieldExit = find.byKey(const Key('constellation.arranging.close'));
final fieldArrange = find.byKey(const Key('constellation.camera.arrange'));
final fieldAccount = find.byKey(const Key('home-account-avatar'));
final fieldSearchInput = find.byType(EditableText);

// Count actual tap nodes, not just the five expected keys. A segmented
// switch can expose two targets even though it has only one widget key.
Rect _bounds(SemanticsNode node) {
  var rect = node.rect;
  for (var n = node; n.parent != null; n = n.parent!) {
    if (n.transform case final matrix?) {
      rect = MatrixUtils.transformRect(matrix, rect);
    }
  }
  return rect;
}

void expectCompactFieldRow(
  WidgetTester tester, {
  bool arranging = false,
  double width = 320,
}) {
  expect(tester.takeException(), isNull);
  final slots = [
    if (arranging) ...[
      fieldExit,
      fieldButton('view_mode'),
    ] else ...[
      for (final id in [
        TestIds.constellationAppBarViewModeOverview,
        TestIds.constellationAppBarViewModeMap,
      ])
        find.ancestor(
          of: find.byKey(TestIds.key(id)),
          matching: find.byType(TextButton),
        ),
      fieldButton('search'),
    ],
    fieldButton('more'),
    fieldButton('create_here'),
    fieldAccount,
  ];
  final y = tester.getCenter(slots.first).dy;
  final mapTop = tester.getTopLeft(find.byType(InteractiveViewer)).dy;
  // The keyboard-only Home skip link is outside the Field toolbar.
  final skipLink = L10n.of(tester.element(slots.first))!.skipToContent;
  final chrome = find.semantics
      .byPredicate((node) {
        final rect = _bounds(node);
        final data = node.getSemanticsData();
        return data.label != skipLink &&
            !node.isMergedIntoParent &&
            data.hasAction(SemanticsAction.tap) &&
            rect.center.dy >= 0 &&
            rect.center.dy < mapTop &&
            rect.center.dx >= 0 &&
            rect.center.dx < width;
      })
      .evaluate()
      .toList();
  for (final node in chrome) {
    final rect = _bounds(node);
    expect(
      rect.shortestSide,
      greaterThanOrEqualTo(kMinInteractiveDimension),
      reason: 'small target: $node',
    );
    // Flutter merges each segment's name into its selected/tap semantics.
    expect(
      node.getSemanticsData().label.trim(),
      isNotEmpty,
      reason: 'unnamed target: $rect',
    );
    final row = chrome.where(
      (other) => _bounds(
        other,
      ).contains(Offset(_bounds(other).center.dx, rect.center.dy)),
    );
    expect(
      row.length,
      lessThanOrEqualTo(slots.length),
      reason: 'too many targets at ${rect.center.dy}',
    );
  }
  final targets =
      chrome
          .where((node) => _bounds(node).top <= y && y < _bounds(node).bottom)
          .toList()
        ..sort((a, b) => _bounds(a).left.compareTo(_bounds(b).left));
  expect(
    targets,
    hasLength(slots.length),
    reason: 'One named target per slot, including Account',
  );
  for (var i = 0; i < slots.length; i++) {
    expect(slots[i].hitTestable(), findsOneWidget);
    final node = targets[i];
    final rect = _bounds(node);
    expect(
      rect.contains(tester.getCenter(slots[i])),
      isTrue,
      reason: 'slot $i: $rect',
    );
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(width));
    if (i > 0) {
      expect(_bounds(targets[i - 1]).right, lessThanOrEqualTo(rect.left));
    }
  }
  for (final name in ['legend', 'filters', 'select', if (arranging) 'search']) {
    expect(fieldButton(name), findsNothing);
  }
}

void expectFieldFocus(WidgetTester tester, Finder opener) {
  final target = tester.element(opener);
  final owner = FocusManager.instance.primaryFocus?.context;
  var focused = owner == target;
  owner?.visitAncestorElements((element) {
    focused = focused || element == target;
    return !focused;
  });
  expect(focused, isTrue, reason: 'Expected focus within $opener, got $owner');
}

Future<void> escapeFieldPopup(WidgetTester tester, Finder opener) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(fieldSearchInput, findsNothing);
  expect(find.bySubtype<PopupMenuItem<dynamic>>(), findsNothing);
  expect(find.byType(TenturaSheetBody), findsNothing);
  expectFieldFocus(tester, opener);
}

Future<void> openFieldSearch(
  WidgetTester tester, {
  bool fromMore = false,
}) async {
  final opener = fieldButton(fromMore ? 'more' : 'search');
  expect(opener.hitTestable(), findsOneWidget);
  final l10n = L10n.of(tester.element(opener))!;
  await tester.tap(opener);
  await tester.pumpAndSettle();
  if (fromMore) {
    final item = find.text(l10n.constellationSearchPeople);
    expect(item, findsOneWidget);
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
  }
  expect(fieldSearchInput, findsOneWidget);
  expect(
    tester.widget<EditableText>(fieldSearchInput).focusNode.hasFocus,
    isTrue,
  );
  // In a wide window the map keeps its own Done beside the search.
  final search = find.byKey(TestIds.key(TestIds.constellationFieldSearch));
  expect(search, findsOneWidget);
  for (final label in ['Done', 'Готово']) {
    for (final done in [find.byTooltip(label), find.text(label)]) {
      expect(
        find.descendant(of: search, matching: done),
        findsNothing,
        reason: 'Search has no $label action',
      );
    }
  }
}

Future<void> typeFieldQuery(WidgetTester tester) async {
  // Separate UndoHistory checkpoints, including the empty initial value.
  await tester.pump(const Duration(milliseconds: 600));
  await tester.enterText(fieldSearchInput, 'a');
  await tester.pump(const Duration(milliseconds: 600));
  expect(tester.widget<EditableText>(fieldSearchInput).controller.text, 'a');
  final l10n = L10n.of(tester.element(fieldSearchInput))!;
  expect(
    find.byTooltip(l10n.capabilitySearchClear).hitTestable(),
    findsOneWidget,
  );
}

Future<void> dragFieldPerson(WidgetTester tester, String id) async {
  final node = find.byKey(TestIds.key(TestIds.graphNode(id)));
  expect(node.hitTestable(), findsOneWidget);
  final start = tester.getCenter(node);
  final drag = await tester.startGesture(start);
  for (var i = 1; i <= 6; i++) {
    await drag.moveTo(start + const Offset(-54, -36) * (i / 6));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await drag.up();
  await tester.pumpAndSettle();
}

Future<void> checkFieldCollapse(
  WidgetTester tester,
  ConstellationCubit field,
  String peer, {
  required bool expanded,
}) async {
  final chip = find.byKey(Key('constellation.overflow.${field.viewerId}'));
  final hint = find.byKey(const Key('constellation.field_hold_hint'));
  final handle = find.byKey(const Key('field.context_sheet.handle'));
  expect(hint, findsOneWidget);
  expect(field.state.field!.requests, isNotEmpty);
  expect(field.overflowHiddenCountByAuthor[field.viewerId], isNotNull);
  await tester.tap(find.byKey(TestIds.key(TestIds.constellationCenterOnMe)));
  await tester.pumpAndSettle();
  expect(chip, findsOneWidget);
  final label = L10n.of(tester.element(chip))!.constellationFewerRequests;
  expect(find.text(label), findsNothing);
  // The unexpanded chip itself can be covered by the hint at large
  // scale. Seed the expanded state before measuring the collapse control.
  field.toggleSatelliteOverflow(field.viewerId);
  await tester.pumpAndSettle();
  expect(find.text(label), findsOneWidget);
  field.selectPerson(peer);
  await tester.pumpAndSettle();
  expect(handle, findsOneWidget);
  if (expanded) {
    final peek = tester.getCenter(handle).dy;
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(tester.getCenter(handle).dy, lessThan(peek));
  }
  expect(find.text(label), findsOneWidget);
  expect(hint, findsOneWidget);
  final collapse = tester.getRect(chip);
  final banner = tester.getRect(hint);
  expect(
    collapse.overlaps(banner),
    isFalse,
    reason: 'collapse: $collapse, hint: $banner',
  );
  expect(chip.hitTestable(), findsOneWidget);
}
