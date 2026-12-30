import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Iterable<ThemeData> get unreadMarkerThemes => [
  TenturaTheme.light(),
  TenturaTheme.dark(),
];

double markerContrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// The painted marker surface, excluding the icon or button it is anchored to.
Finder paintedMarkerDecoration(WidgetTester tester, Finder marker) {
  expect(marker, findsOneWidget);
  final child = tester.widget(marker);
  final anchor = child is Badge ? child.child : null;
  final anchorDecorations = anchor == null
      ? <Element>{}
      : find
            .descendant(
              of: find.byWidget(anchor),
              matching: find.byType(DecoratedBox),
              matchRoot: true,
            )
            .evaluate()
            .toSet();
  final decorations = find.descendant(
    of: marker,
    matching: find.byElementPredicate((element) {
      final box = element.widget;
      return box is DecoratedBox &&
          _fill(box) != null &&
          !anchorDecorations.contains(element);
    }),
    matchRoot: true,
  );
  expect(decorations, findsOneWidget, reason: 'One painted fill under $marker');
  return decorations;
}

Color? _fill(DecoratedBox box) => switch (box.decoration) {
  BoxDecoration(:final color) => color,
  ShapeDecoration(:final color) => color,
  _ => null,
};

/// Read the rendered decoration, not a Badge property or an inherited style
/// which another local override might replace.
Color paintedMarkerFill(WidgetTester tester, Finder marker) => _fill(
  tester.widget<DecoratedBox>(paintedMarkerDecoration(tester, marker)),
)!;

Color? paintedMarkerLabel(WidgetTester tester, Finder marker, String label) {
  final text = find.descendant(of: marker, matching: find.text(label));
  expect(text, findsOneWidget);
  return tester.renderObject<RenderParagraph>(text).text.style?.color;
}

void expectMarkerContrast(Color fill, Color surface, {String? reason}) {
  expect(
    markerContrast(fill, surface),
    greaterThanOrEqualTo(3),
    reason: reason,
  );
}

void expectUnreadMarker(
  WidgetTester tester,
  Finder marker, {
  required List<Color> surfaces,
  String? label,
}) {
  final fill = paintedMarkerFill(tester, marker);
  final scheme = Theme.of(tester.element(marker)).colorScheme;
  final ink = label == null ? null : paintedMarkerLabel(tester, marker, label);
  // Check visibility independently of the role: a grey dot can pass contrast
  // and a primary dot can fail it against the wrong backdrop.
  for (final surface in surfaces) {
    expectMarkerContrast(fill, surface, reason: '$marker against $surface');
  }
  expect(
    (fill, ink),
    (scheme.primary, label == null ? null : scheme.onPrimary),
    reason: '$marker must use the accent for unread activity',
  );
  if (ink != null) {
    expect(markerContrast(fill, ink), greaterThanOrEqualTo(4.5));
  }
}
