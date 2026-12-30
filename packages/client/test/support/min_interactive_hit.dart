import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'alignment_expectations.dart';

/// Laid-out bounds for [target] meet the 48×48 dp phone minimum.
void expectMinInteractiveHit(
  WidgetTester tester,
  Finder target, {
  String? reason,
}) {
  expect(target, findsOneWidget, reason: reason);
  final rect = tester.getRect(target);
  expect(
    rect.size.shortestSide,
    greaterThanOrEqualTo(kMinInteractiveDimension),
    reason: '${reason ?? target.toString()}: $rect',
  );
}

/// Semantics hit bounds for [target] meet the 48×48 dp minimum.
void expectMinSemanticsHit(WidgetTester tester, Finder target) {
  final handle = tester.ensureSemantics();
  try {
    expect(target, findsOneWidget);
    final rect = tester.getSemantics(target).rect;
    expect(
      rect.size.shortestSide,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
  } finally {
    handle.dispose();
  }
}

/// Taps one logical pixel inside the top edge of [target]'s bounds.
Future<void> tapNearTopEdge(WidgetTester tester, Finder target) async {
  final rect = tester.getRect(target);
  await tester.tapAt(rect.topCenter + const Offset(0, 1));
}

/// Taps one logical pixel inside the bottom edge of [target]'s bounds.
Future<void> tapNearBottomEdge(WidgetTester tester, Finder target) async {
  final rect = tester.getRect(target);
  await tester.tapAt(rect.bottomCenter - const Offset(0, 1));
}

/// Layout box, semantics hit bounds and pointer dispatch at the 48×48 corners.
void expectMinInteractiveHitDispatch(
  WidgetTester tester,
  Finder target, {
  String? reason,
}) {
  expectMinInteractiveHit(tester, target, reason: reason);
  expectMinSemanticsHit(tester, target);
  expect(
    missedTargetEdges(tester, target),
    isEmpty,
    reason: reason ?? target.toString(),
  );
}
