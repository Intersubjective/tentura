import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

final selectionBar = find.byKey(const Key('constellation.selection.bar'));
final arrangingToolbar = find.byKey(
  const Key('constellation.arranging.toolbar'),
);
final selectionCount = find.byKey(const Key('constellation.selection.count'));

Finder _entry(Finder surface, String noun) => find.descendant(
  of: surface,
  matching: find.textContaining(noun),
);

Finder _removeTooltip(Finder surface, String noun) => find.descendant(
  of: surface,
  // The disabled sector button also names all three categories.
  matching: find.byTooltip(
    RegExp(
      '^(?=.*(?:remove|deselect|clear|убрать|снять|исключить|удалить))(?=.*$noun).*',
      caseSensitive: false,
    ),
  ),
);

/// Restrict the checks to the selection, not the nearby visibility filters.
void expectSelectionCategories(
  WidgetTester tester, {
  required int people,
  int requests = 0,
  int posts = 0,
  bool arranging = false,
}) {
  final surface = arranging ? arrangingToolbar : selectionBar;
  expect(surface, findsOneWidget);
  final context = tester.element(surface);
  final l10n = L10n.of(context)!;
  expect(
    tester.widget<Text>(selectionCount).data,
    l10n.constellationSelectionCount(people + requests + posts),
  );
  for (final (noun, count) in [
    (l10n.constellationFieldSearchPeople, people),
    (l10n.constellationFieldSearchRequests, requests),
    (l10n.constellationFieldSearchPosts, posts),
  ]) {
    final entry = _entry(surface, noun);
    if (count == 0) {
      expect(entry, findsNothing);
      expect(_removeTooltip(surface, noun), findsNothing);
    } else {
      expect(entry, findsOneWidget, reason: 'One entry for $noun $count');
      expect(
        tester.widget<Text>(entry).data,
        matches(RegExp('(?:^|[^0-9])$count(?![0-9])')),
        reason: 'The $noun entry must show its own count',
      );
    }
  }
}

/// The entry itself can be a button, or it can have a named remove control.
Finder removeCategory(String noun, {bool arranging = false}) {
  final surface = arranging ? arrangingToolbar : selectionBar;
  final action = _removeTooltip(surface, noun);
  return action.evaluate().isNotEmpty ? action : _entry(surface, noun);
}

Future<void> tapCategory(
  WidgetTester tester,
  String noun, {
  bool arranging = false,
}) async {
  final action = removeCategory(noun, arranging: arranging);
  expect(action, findsOneWidget, reason: 'Remove $noun from the selection');
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

/// Drag on blank map, not on a node. Check the box was actually drawn before
/// release so an ignored gesture cannot pass a negative selection assertion.
Future<void> drawSelectionBox(
  WidgetTester tester,
  Rect bounds, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  final box = find.byKey(const Key('constellation.selection.box_rect'));
  expect(tester.getRect(box).contains(bounds.topLeft), isTrue);
  final pointer = await tester.startGesture(bounds.topLeft, kind: kind);
  for (var i = 1; i <= 10; i++) {
    await pointer.moveTo(
      Offset.lerp(bounds.topLeft, bounds.bottomRight, i / 10)!,
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(tester.widget<CustomPaint>(box).painter, isNotNull);
  await pointer.up();
  await tester.pump();
  await tester.pump();
}
