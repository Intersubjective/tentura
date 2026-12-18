import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Flutter only permits getDistanceToBaseline during parent layout. Reuse
/// the rendered paragraph's resolved span, constraints and scaler to obtain
/// all visible line baselines (including the last line before an ellipsis).
List<double> baselines(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final painter =
      TextPainter(
        text: paragraph.text,
        textAlign: paragraph.textAlign,
        textDirection: paragraph.textDirection,
        textScaler: paragraph.textScaler,
        maxLines: paragraph.maxLines,
        locale: paragraph.locale,
        strutStyle: paragraph.strutStyle,
        textHeightBehavior: paragraph.textHeightBehavior,
        textWidthBasis: paragraph.textWidthBasis,
        ellipsis: paragraph.overflow == TextOverflow.ellipsis ? '…' : null,
      )..layout(
        minWidth: paragraph.constraints.minWidth,
        maxWidth: paragraph.constraints.maxWidth,
      );
  try {
    expect(painter.height, closeTo(paragraph.size.height, .01));
    final top = paragraph.localToGlobal(Offset.zero).dy;
    return [
      for (final line in painter.computeLineMetrics()) top + line.baseline,
    ];
  } finally {
    painter.dispose();
  }
}

double firstBaseline(WidgetTester tester, Finder text) =>
    baselines(tester, text).first;

void expectGutters(Rect owner, Rect content, double inset) {
  expect(
    content.left - owner.left,
    closeTo(inset, .01),
    reason: 'start gutter of $content in $owner',
  );
  expect(
    owner.right - content.right,
    closeTo(inset, .01),
    reason: 'end gutter of $content in $owner',
  );
}

/// Compare actual pointer dispatch, not the size of the button's paint box.
/// Material may redirect hits outside that box into its padded child. A
/// neighbour, card body or scroll view must not take over at any edge.
List<Offset> missedTargetEdges(WidgetTester tester, Finder action) {
  final center = tester.getCenter(action);
  RenderPointerListener? receiver(Offset point) => tester
      .hitTestOnBinding(point)
      .path
      .map((entry) => entry.target)
      .whereType<RenderPointerListener>()
      .where((listener) => listener.onPointerDown != null)
      .firstOrNull;
  final target = receiver(center);
  expect(target, isNotNull, reason: 'No pointer receiver at $action');
  const edge = kMinInteractiveDimension / 2 - .01;
  return [
    for (final dx in [-edge, 0.0, edge])
      for (final dy in [-edge, 0.0, edge])
        if (receiver(center + Offset(dx, dy)) != target) Offset(dx, dy),
  ];
}
