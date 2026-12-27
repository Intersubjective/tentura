import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/design_system/components/tentura_tree_item.dart'
    show TenturaTreePainter;

const _elbow = 44.0;

Future<void> _pump(
  WidgetTester tester,
  List<int> depths, {
  TextDirection direction = TextDirection.ltr,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final positions = TenturaTreePosition.of(depths);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: ListView(
              children: [
                for (final (i, position) in positions.indexed)
                  TenturaTreeItem(
                    position: position,
                    gapAbove: i == 0 ? 0 : 12,
                    elbow: _elbow,
                    // Cards of different heights.
                    child: SizedBox(key: ValueKey(i), height: 100.0 + 30 * i),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// All lines in screen coordinates: vertical ones top to bottom.
({List<Rect> trunks, List<Rect> branches}) _lines(WidgetTester tester) {
  final trunks = <Rect>[];
  final branches = <Rect>[];
  final paints = find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is TenturaTreePainter,
  );
  for (final element in paints.evaluate()) {
    final box = element.renderObject! as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    final painter =
        (element.widget as CustomPaint).painter! as TenturaTreePainter;
    for (final (from, to) in painter.lines(box.size)) {
      final line = Rect.fromPoints(origin + from, origin + to);
      (line.width == 0 ? trunks : branches).add(line);
    }
  }
  return (trunks: trunks, branches: branches);
}

/// The trunks at [x], joined where one ends and the next starts.
List<(double, double)> _runs(List<Rect> trunks, double x) {
  final parts = trunks.where((t) => (t.left - x).abs() < 0.01).toList()
    ..sort((a, b) => a.top.compareTo(b.top));
  final runs = <(double, double)>[];
  for (final part in parts) {
    if (runs.isNotEmpty && part.top <= runs.last.$2 + 0.01) {
      runs.last = (runs.last.$1, part.bottom);
    } else {
      runs.add((part.top, part.bottom));
    }
  }
  return runs;
}

void main() {
  Rect card(WidgetTester tester, int i) =>
      tester.getRect(find.byKey(ValueKey(i)));

  for (final width in [390.0, 1440.0]) {
    testWidgets('one trunk runs from the parent past the gaps to the last '
        'child at $width px', (tester) async {
      // 0 ├1 ├2 │└3 └4, then a card of its own.
      await _pump(tester, [0, 1, 1, 2, 1, 0], width: width);
      final step = tester
          .element(find.byKey(const ValueKey(0)))
          .tt
          .screenHPadding;
      for (final (i, depth) in [0, 1, 1, 2, 1, 0].indexed) {
        expect(card(tester, i).left, step * depth);
      }
      final (:trunks, :branches) = _lines(tester);

      final outer = _runs(trunks, step / 2);
      expect(outer, hasLength(1), reason: 'unbroken across every gap');
      // It starts at the rounded edge of the parent, not under it.
      final radius = tester
          .element(find.byKey(const ValueKey(0)))
          .tt
          .cardRadius;
      expect(
        outer.single.$1,
        inInclusiveRange(
          card(tester, 0).bottom - radius,
          card(tester, 0).bottom,
        ),
      );
      expect(outer.single.$2, card(tester, 4).top + _elbow);

      final inner = _runs(trunks, step * 1.5);
      expect(inner, hasLength(1));
      expect(inner.single.$1, lessThanOrEqualTo(card(tester, 2).bottom));
      expect(inner.single.$2, card(tester, 3).top + _elbow);

      // A branch reaches the edge of each child, and nothing else.
      expect(branches, hasLength(4));
      for (final (branch, i) in [(0, 1), (1, 2), (2, 3), (3, 4)]) {
        final rect = card(tester, i);
        expect(branches[branch].right, rect.left);
        expect(branches[branch].left, rect.left - step / 2);
        expect(branches[branch].top, rect.top + _elbow);
      }
    });
  }

  testWidgets('a level with nothing more below leaves no trunk', (
    tester,
  ) async {
    // 0 └1 └2: the outer trunk stops at its last child.
    await _pump(tester, [0, 1, 2]);
    final (:trunks, branches: _) = _lines(tester);
    expect(_runs(trunks, 8).single.$2, card(tester, 1).top + _elbow);
    expect(_runs(trunks, 24).single.$2, card(tester, 2).top + _elbow);
  });

  testWidgets('a flat list has no lines', (tester) async {
    await _pump(tester, [0, 0]);
    expect(_lines(tester).trunks, isEmpty);
  });

  testWidgets('the lines stand on the right in a right-to-left layout', (
    tester,
  ) async {
    await _pump(tester, [0, 1], direction: TextDirection.rtl);
    final (:trunks, :branches) = _lines(tester);
    expect(trunks.single.left, 390 - 8);
    expect(branches.single.left, card(tester, 1).right);
  });

  test('past the deepest indent items stand beside their parent', () {
    final positions = TenturaTreePosition.of([0, 1, 2, 3, 4, 5, 1]);
    expect(positions.map((p) => p.depth), [0, 1, 2, 3, 4, 4, 1]);
    // The first of the two at the deepest level is a ├, the second a └.
    expect(positions[4].levelContinues, [true, false, false, true]);
    expect(positions[5].levelContinues, [true, false, false, false]);
    expect(positions[5].firstChild, isFalse);
  });
}
